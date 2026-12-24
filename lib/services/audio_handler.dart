import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'youtube_web_player.dart';

/// Audio player handler that routes YouTube playback to a native WebView
/// (YouTube IFrame API) on Android, and uses just_audio for local files
/// and non-Android platforms.
class AudioPlayerHandler extends BaseAudioHandler {
  final AudioPlayer _player;
  final YouTubeWebPlayer _webPlayer;
  final VoidCallback? onSkipToNext;
  final VoidCallback? onSkipToPrevious;
  final VoidCallback? onPlay;
  /// Called when IFrame embedding is disabled (error 101/150/152).
  /// Provides the videoId so the caller can fall back to server proxy.
  final void Function(String videoId)? onEmbeddingError;

  bool _usingWebView = false;
  String? _currentVideoId;
  MediaItem? _currentItem;
  StreamSubscription? _webStateSub;
  StreamSubscription? _webPlayingSub;
  StreamSubscription? _webErrorSub;
  // Set to true right after play() so buffering stateChange events don't
  // flip the icon back to paused before the player confirms playing=1.
  bool _optimisticPlaying = false;
  // Set when pause() is issued. The YouTube iframe sometimes fires ENDED
  // (state 0) instead of PAUSED (state 2) when pausing during buffering —
  // treating that as song completion skipped to the next track seconds
  // after the user tapped pause. While this window is open, an ENDED event
  // is demoted to a pause.
  bool _pauseRequested = false;

  /// True when the WebView IFrame player is the active backend. Used by the
  /// provider to treat YouTube 'ended' as authoritative song completion.
  bool get isUsingWebView => _usingWebView;

  // Merged streams: just_audio OR WebView events, whichever backend is active.
  // The provider subscribes once at init, so a getter that switches on
  // _usingWebView at read time would permanently bind to the wrong backend.
  final _positionMerger = StreamController<Duration>.broadcast();
  final _durationMerger = StreamController<Duration?>.broadcast();
  final _playingMerger = StreamController<bool>.broadcast();

  static bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  AudioPlayerHandler({
    AudioPlayer? player,
    YouTubeWebPlayer? webPlayer,
    this.onSkipToNext,
    this.onSkipToPrevious,
    this.onPlay,
    this.onEmbeddingError,
  })  : _player = player ?? AudioPlayer(androidApplyAudioAttributes: false),
        _webPlayer = webPlayer ?? YouTubeWebPlayer.instance {
    _init();
  }

  void _init() {
    DateTime lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
    PlaybackState? pending;
    Timer? throttleTimer;

    void emit(PlaybackState state) {
      final now = DateTime.now();
      if (now.difference(lastEmit).inMilliseconds >= 250) {
        lastEmit = now;
        playbackState.add(state);
      } else {
        pending = state;
        throttleTimer ??= Timer(const Duration(milliseconds: 250), () {
          throttleTimer = null;
          if (pending != null) {
            lastEmit = DateTime.now();
            playbackState.add(pending!);
            pending = null;
          }
        });
      }
    }

    _player.playbackEventStream.map(_transformEvent).listen((state) {
      if (!_usingWebView) emit(state);
    });

    // Forward just_audio streams into merged controllers (only when not using WebView)
    _player.positionStream.listen((p) { if (!_usingWebView) _positionMerger.add(p); });
    _player.durationStream.listen((d) { if (!_usingWebView) _durationMerger.add(d); });
    _player.playingStream.listen((v) { if (!_usingWebView) _playingMerger.add(v); });

    // Listen to WebView player events
    _webStateSub = _webPlayer.stateStream.listen((state) {
      if (_usingWebView) {
        // If we optimistically set playing=true (after play() command), hold
        // that state until the WebView confirms playing (state 1). Buffering
        // (state 3) arrives first and would flip the icon back to paused.
        if (_optimisticPlaying) {
          if (state == YtWebPlayerState.playing) {
            _optimisticPlaying = false; // confirmed — resume normal emission
          } else if (state == YtWebPlayerState.buffering ||
                     state == YtWebPlayerState.loading) {
            // Still loading — keep optimistic playing=true, skip emission
            _playingMerger.add(true);
            return;
          } else {
            // Unexpected state (error, paused, etc.) — clear optimism
            _optimisticPlaying = false;
          }
        }

        _emitWebViewState();
        _playingMerger.add(_webPlayer.isPlaying);
        debugPrint('[AudioHandler] webview state: $state pos=${_webPlayer.position.inSeconds}s');

        // A pause was just requested and the iframe reported ENDED instead of
        // PAUSED (known quirk when pausing during buffering). Demote it: the
        // song is not finished, the user asked to pause.
        if (state == YtWebPlayerState.ended && _pauseRequested) {
          debugPrint('[AudioHandler] ENDED right after pause — treating as PAUSED');
          _pauseRequested = false;
          _emitWebViewStatePlaying(false);
          return;
        }

        if (state == YtWebPlayerState.ended) {
          playbackState.add(playbackState.value.copyWith(
            processingState: AudioProcessingState.completed,
            playing: false,
          ));
          // Provider's playbackState listener handles nextSong() with
          // _lastCompletedSongId dedup. No second skip needed here.
        }
      }
    });
    _webPlayingSub = _webPlayer.playingStream.listen((v) {
      if (_usingWebView) _playingMerger.add(v);
    });
    _webPlayer.positionStream.listen((p) { if (_usingWebView) _positionMerger.add(p); });
    _webPlayer.durationStream.listen((d) { if (_usingWebView) _durationMerger.add(d); });
    _webErrorSub = _webPlayer.errorStream.listen((error) {
      if (!_usingWebView) return;
      // Error format: "code:message"
      // All error codes are unrecoverable for this video — emit stopped state
      // first so the UI reflects playing=false, then skip to next.
      final vid = _currentVideoId;
      if (vid != null) {
        _emitWebViewStatePlaying(false);
        _usingWebView = false;
        onEmbeddingError?.call(vid);
      }
    });
  }

  void _emitWebViewState() {
    _emitWebViewStatePlaying(_webPlayer.isPlaying);
  }

  void _emitWebViewStatePlaying(bool playing) {
    _playingMerger.add(playing);
    final processingState = _webPlayer.state == YtWebPlayerState.error
        ? AudioProcessingState.error
        : AudioProcessingState.ready;
    playbackState.add(PlaybackState(
      controls: _buildControls(playing),
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: processingState,
      playing: playing,
      updatePosition: _webPlayer.position,
      bufferedPosition: _webPlayer.position,
      speed: 1.0,
      queueIndex: 0,
    ));
  }

  bool _nextEnabled = true;
  set nextEnabled(bool value) => _nextEnabled = value;

  List<MediaControl> _buildControls(bool playing) => [
    MediaControl.skipToPrevious,
    if (playing) MediaControl.pause else MediaControl.play,
    if (_nextEnabled) MediaControl.skipToNext,
  ];

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: _buildControls(_player.playing),
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: _player.playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _player.currentIndex,
    );
  }

  @override
  Future<void> play() async {
    if (_usingWebView) {
      _optimisticPlaying = true;      // set before await so the guard is active
      _pauseRequested = false;        // user resumed — ENDED is real again
      _emitWebViewStatePlaying(true); // update UI immediately
      await _webPlayer.play();
      final current = mediaItem.value;
      if (current != null) mediaItem.add(current);
    } else if (_player.processingState == ProcessingState.idle) {
      onPlay?.call();
    } else {
      await _player.play();
      final current = mediaItem.value;
      if (current != null) mediaItem.add(current);
      playbackState.add(_transformEvent(_player.playbackEvent));
    }
  }

  @override
  Future<void> pause() async {
    if (_usingWebView) {
      _optimisticPlaying = false;
      _pauseRequested = true;
      _emitWebViewStatePlaying(false); // update UI immediately
      debugPrint('[AudioHandler] pause -> WebView pauseVideo cmd');
      await _webPlayer.pause();
    } else {
      await _player.pause();
      playbackState.add(_transformEvent(_player.playbackEvent));
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (_usingWebView) {
      await _webPlayer.seek(position);
    } else {
      await _player.seek(position);
    }
  }

  @override
  Future<void> skipToNext() async => onSkipToNext?.call();

  @override
  Future<void> skipToPrevious() async => onSkipToPrevious?.call();

  @override
  Future<void> stop() async {
    if (_usingWebView) {
      await _webPlayer.stop();
      await _webPlayer.releaseWakeLock();
      _usingWebView = false;
    }
    await _player.stop();
    return super.stop();
  }

  Future<void> setAudioSource(String url, MediaItem item, {String? videoId, Duration? start}) async {
    _pauseRequested = false; // new track — a real ENDED must not be demoted
    final isLocal = url.startsWith('/') || url.startsWith('file://');

    // On Android, route YouTube playback through the WebView IFrame player.
    // This bypasses rqh=1/PO-token restrictions that block direct HTTP streams.
    if (!isLocal && _isAndroid && videoId != null && videoId.isNotEmpty) {
      _usingWebView = true;
      _optimisticPlaying = false;
      _currentVideoId = videoId;
      _currentItem = item;
      try { await _player.stop(); } catch (_) {}
      mediaItem.add(item);
      // Park the WebView in the overlay window — a covered WebView makes
      // YouTube's embed visibility check fail, pausing playback after ~40s.
      await _webPlayer.ensureOverlay();
      // Resume support: pass the start offset into the IFrame load itself —
      // a separate seek() after load races the player's internal state and
      // gets dropped on a fresh app start.
      await _webPlayer.load(videoId, start: start, autoplay: true);
      _emitWebViewState();
      return;
    }

    // Local files and non-Android: use just_audio
    _usingWebView = false;
    final uri = isLocal ? Uri.file(url) : Uri.parse(url);
    final headers = isLocal ? null : _headersForUrl(url);
    await _player.setAudioSource(AudioSource.uri(
      uri,
      tag: item,
      headers: (headers == null || headers.isEmpty) ? null : headers,
    ));
    mediaItem.add(item);
    playbackState.add(_transformEvent(_player.playbackEvent));
  }

  Map<String, String> _headersForUrl(String url) {
    return {
      'user-agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.18 Safari/537.36',
      'cookie': 'CONSENT=YES+cb',
      'accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.9',
      'accept-language': 'en-US,en;q=0.5',
    };
  }

  // Position/duration getters — always use merged streams so the provider's
  // subscriptions (created once at init) receive events from whichever backend
  // is currently active.
  Stream<Duration> get positionStream => _positionMerger.stream;
  Duration get currentPosition =>
      _usingWebView ? _webPlayer.position : _player.position;
  Duration get duration =>
      _usingWebView ? _webPlayer.duration : (_player.duration ?? Duration.zero);
  Stream<Duration?> get durationStream => _durationMerger.stream;
  Stream<bool> get playingStream => _playingMerger.stream;

  void dispose() {
    _webStateSub?.cancel();
    _webPlayingSub?.cancel();
    _webErrorSub?.cancel();
  }
}
