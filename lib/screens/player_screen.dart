import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:io';
import '../l10n/app_localizations.dart';
import '../providers/music_player_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/download_manager.dart';
import '../services/audio_cache_service.dart';
import '../services/download_service.dart';
import '../services/youtube_service.dart';
import '../services/audio_stream_resolver.dart';
import '../services/whisper_service.dart';
import '../models/music_models.dart';
import '../models/transcription_segment.dart';
import '../widgets/waveform_progress_bar.dart';
import '../widgets/floating_particles.dart';
import '../widgets/cached_thumb.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with TickerProviderStateMixin {
  final _downloadService = DownloadService();
  final _youtubeService = YouTubeService();

  late final AnimationController _rotationController;
  late final AnimationController _bgAnimationController;
  late final AnimationController _pulseController;

  Offset _tiltOffset = Offset.zero;
  int _coverStyle = 0;

  String? _lyrics;
  bool _lyricsLoading = false;
  bool _showLyrics = false;
  String? _lastLyricsKey;

  final WhisperService _whisper = WhisperService.instance;
  List<TranscriptionSegment> _transcriptionSegments = [];
  bool _isTranscribing = false;
  bool _showTranscription = false;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    );
    _bgAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 60),
    )..repeat(reverse: true);

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _rotationController.dispose();
    _bgAnimationController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _fetchLyrics(String title, String artist) async {
    final key = '$title|$artist';
    if (key == _lastLyricsKey) return;
    _lastLyricsKey = key;
    setState(() {
      _lyricsLoading = true;
      _lyrics = null;
    });
    try {
      final uri = Uri.parse(
          'https://api.lyrics.ovh/v1/${Uri.encodeComponent(artist)}/${Uri.encodeComponent(title)}');
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (mounted) setState(() => _lyrics = data['lyrics'] as String?);
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _lyricsLoading = false);
    }
  }

  Future<void> _transcribeSong(Song song) async {
    // Prefer the permanent download; fall back to the streamed-audio cache so
    // songs the user has listened to (but not downloaded) can be transcribed.
    final downloadedPath = await _downloadService.getDownloadedPath(song);
    var audioPath =
        downloadedPath ?? await AudioCacheService().getCachedAudioPath(song.id);
    if (audioPath == null) {
      // Streamed (WebView) playback never writes a local file, so resolve the
      // real stream URL and cache it now — otherwise transcription always
      // fails with "download the song first" for songs the user just played.
      // The native resolver is what downloads use (youtube_explode is
      // unreliable on-device); fall back to the explode gateway.
      var url = '';
      try {
        final resolved = await AndroidAudioStreamResolver().resolve(song.id);
        url = resolved.url;
      } catch (_) {}
      if (url.isEmpty) {
        final gatewayUrl = await _youtubeService.getAudioUrl(song.id);
        if (!gatewayUrl.startsWith('yt:')) url = gatewayUrl;
      }
      if (url.isNotEmpty) {
        audioPath = await AudioCacheService().cacheFromUrl(song.id, url);
      }
    }
    final audioFile = audioPath != null ? File(audioPath) : null;
    if (audioFile == null || !await audioFile.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(AppLocalizations.of(context)!.playerTranscribeNeedsDownload),
          behavior: SnackBarBehavior.floating,
        ));
      }
      return;
    }
    setState(() {
      _isTranscribing = true;
      _transcriptionSegments = [];
    });
    try {
      // Startup starts the model download in the background, so on a fresh
      // install the user can tap Transcribe before it has finished. Wait on
      // the same shared download instead of failing with "model not ready".
      if (!_whisper.isModelReady) {
        final ready = await _whisper.ensureDefaultModel();
        if (!mounted) return;
        if (!ready) {
          setState(() => _isTranscribing = false);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(AppLocalizations.of(context)!
                .playerTranscribeError('Whisper model not available')),
            behavior: SnackBarBehavior.floating,
          ));
          return;
        }
      }
      await for (final event
          in _whisper.transcribe(song: song, audioFile: audioFile)) {
        if (!mounted) break;
        switch (event.type) {
          case WhisperEventType.segment:
            if (event.segment != null) {
              setState(() => _transcriptionSegments.add(event.segment!));
            }
          case WhisperEventType.complete:
            setState(() => _isTranscribing = false);
            if (_transcriptionSegments.isNotEmpty) {
              await _whisper.saveCachedSegments(song, _transcriptionSegments);
            }
            break;
          case WhisperEventType.error:
            setState(() => _isTranscribing = false);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(AppLocalizations.of(context)!
                  .playerTranscribeError(event.message ?? '')),
              behavior: SnackBarBehavior.floating,
            ));
            break;
          default:
            break;
        }
      }
    } catch (e) {
      if (mounted) setState(() => _isTranscribing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final accentColor = theme.accentColor;

    return Consumer<MusicPlayerProvider>(
      builder: (context, player, _) {
        final song = player.currentSong;
        if (song == null) {
          return Scaffold(
              body: Center(
                  child: Text(AppLocalizations.of(context)!.playerNoSong)));
        }

        if (player.isPlaying) {
          if (!_rotationController.isAnimating) _rotationController.repeat();
          if (!_pulseController.isAnimating) {
            _pulseController.repeat(reverse: true);
          }
        } else {
          if (_rotationController.isAnimating) _rotationController.stop();
          if (_pulseController.isAnimating) _pulseController.stop();
        }

        final isLoading =
            player.isLoadingAudio(song.id) || player.isTransitioning;

        return Scaffold(
          body: Stack(
            children: [
              // 1. Cinematic Background with Pulse
              AnimatedBuilder(
                animation: _bgAnimationController,
                builder: (context, child) {
                  return Transform.scale(
                    scale: 1.2 + (_bgAnimationController.value * 0.15),
                    child: Transform.rotate(
                      angle: _bgAnimationController.value * 0.05,
                      child: child,
                    ),
                  );
                },
                child: CachedThumb(
                  imageUrl: song.imageUrl,
                  width: double.infinity,
                  height: double.infinity,
                  fallback: Container(color: Colors.black),
                ),
              ),
              FloatingParticles(color: accentColor),
              Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.4),
                          Colors.black.withValues(alpha: 0.7),
                          Colors.black.withValues(alpha: 0.9),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Dynamic Aura Pulse using normalized accent color
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, _) => Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment.center,
                        radius: 0.8 + (_pulseController.value * 0.4),
                        colors: [
                          accentColor.withValues(
                              alpha: 0.25 * _pulseController.value),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 2. Main Content
              SafeArea(
                child: Column(
                  children: [
                    _buildAppBar(context, player, song),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 500),
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: child,
                        ),
                        child: _showTranscription
                            ? _buildTranscriptionView(song)
                            : _showLyrics
                                ? _buildLyricsView(song)
                                : _buildPlayerView(context, player, song,
                                    isLoading, accentColor),
                      ),
                    ),
                    _buildBottomControls(context, player, song),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAppBar(BuildContext context, MusicPlayerProvider player, song) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            tooltip: 'Close player',
            icon: Semantics(
              label: 'Close player',
              button: true,
              child: const Icon(Icons.keyboard_arrow_down_rounded,
                  size: 40, color: Colors.white70),
            ),
            onPressed: () => Navigator.pop(context),
          ),
          Column(
            children: [
              Text(
                player.genreRadioLabel != null
                    ? l10n.playerMoreLike(player.genreRadioLabel!.toUpperCase())
                    : l10n.playerPlayingFromQueue,
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 2.0,
                  color: player.genreRadioLabel != null
                      ? Colors.white.withValues(alpha: 0.75)
                      : Colors.white.withValues(alpha: 0.4),
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                l10n.playerNowPlayingLabel,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white70),
            onPressed: () {
              HapticFeedback.mediumImpact();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPlayerView(BuildContext context, MusicPlayerProvider player,
      song, bool isLoading, Color accentColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        children: [
          const Spacer(),
          // 3D TILT ALBUM ART WITH SWIPE
          GestureDetector(
            onPanUpdate: (details) {
              setState(() {
                _tiltOffset += details.delta / 1000;
                _tiltOffset = Offset(_tiltOffset.dx.clamp(-0.25, 0.25),
                    _tiltOffset.dy.clamp(-0.25, 0.25));
              });
            },
            onPanEnd: (details) {
              final velocity = details.velocity.pixelsPerSecond.dx;
              if (velocity > 500) {
                HapticFeedback.mediumImpact();
                player.previousSong();
              } else if (velocity < -500) {
                HapticFeedback.mediumImpact();
                player.nextSong();
              }
              setState(() => _tiltOffset = Offset.zero);
            },
            onTap: () {
              HapticFeedback.lightImpact();
              setState(() => _coverStyle = (_coverStyle + 1) % 3);
            },
            child: AnimatedScale(
              scale: player.isPlaying ? 1.0 : 0.88,
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOutBack,
              child: Transform(
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.001) // perspective
                  ..rotateX(-_tiltOffset.dy)
                  ..rotateY(_tiltOffset.dx),
                alignment: FractionalOffset.center,
                child: Stack(
                  children: [
                    _buildCover(song, isLoading),
                    // Dynamic Reflection Overlay
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 100),
                          decoration: BoxDecoration(
                            shape: _coverStyle == 2
                                ? BoxShape.rectangle
                                : BoxShape.circle,
                            borderRadius: _coverStyle == 2
                                ? BorderRadius.circular(32)
                                : null,
                            gradient: LinearGradient(
                              begin: Alignment(
                                  _tiltOffset.dx * 4, _tiltOffset.dy * 4),
                              end: Alignment(
                                  -_tiltOffset.dx * 4, -_tiltOffset.dy * 4),
                              colors: [
                                Colors.white.withValues(alpha: 0.15),
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.1),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Spacer(),
          // Track Info
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.8),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      song.artist,
                      style: TextStyle(
                          fontSize: 18,
                          color: Colors.white.withValues(alpha: 0.5),
                          fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              FutureBuilder<bool>(
                future: player.isLiked(song.id),
                builder: (context, snap) {
                  final liked = snap.data ?? false;
                  return IconButton(
                    icon: Icon(
                      liked
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: liked ? accentColor : Colors.white60,
                      size: 32,
                    ),
                    onPressed: () {
                      HapticFeedback.mediumImpact();
                      player.toggleLike(song);
                    },
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 24),
          _buildWaveformProgressBar(player, song, accentColor),
          const SizedBox(height: 16),
          _buildMainControls(player, song, isLoading),
          const Spacer(),
        ],
      ),
    );
  }

  Widget _buildWaveformProgressBar(
      MusicPlayerProvider player, song, Color accentColor) {
    return StreamBuilder<Duration>(
      stream: player.positionStream,
      builder: (context, snap) {
        final position = snap.data ?? player.currentPosition;
        final total = player.totalDuration;
        final progress = total.inSeconds > 0
            ? (position.inSeconds / total.inSeconds).clamp(0.0, 1.0)
            : 0.0;

        return Column(
          children: [
            WaveformProgressBar(
              progress: progress,
              isPlaying: player.isPlaying,
              color: accentColor,
              songId: song.id,
              onSeek: (p) {
                HapticFeedback.selectionClick();
                player.seekTo(Duration(seconds: (p * total.inSeconds).toInt()));
              },
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_fmt(position),
                      style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          fontFamily: 'monospace')),
                  Text(_fmt(total),
                      style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          fontFamily: 'monospace')),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMainControls(MusicPlayerProvider player, song, bool isLoading) {
    final theme = Theme.of(context);
    // Spinner on play button only while the audio URL is being fetched.
    // isTransitioning (WebView load) is fast enough that blocking play/pause
    // is disruptive — keep it only for disabling the next button.
    final isAudioLoading = player.isLoadingAudio(song.id);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          icon: Icon(Icons.shuffle_rounded,
              color: player.isShuffled
                  ? theme.colorScheme.primary
                  : Colors.white54),
          onPressed: () {
            HapticFeedback.lightImpact();
            player.toggleShuffle();
          },
        ),
        IconButton(
          icon: const Icon(Icons.skip_previous_rounded,
              size: 48, color: Colors.white),
          onPressed: () {
            HapticFeedback.mediumImpact();
            player.previousSong();
          },
        ),
        GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            player.isPlaying ? player.pause() : player.resume();
          },
          child: Container(
            height: 80,
            width: 80,
            decoration: const BoxDecoration(
                color: Colors.white, shape: BoxShape.circle),
            child: isAudioLoading
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: CircularProgressIndicator(
                        strokeWidth: 3, color: Colors.black),
                  )
                : Icon(
                    player.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 48,
                    color: Colors.black,
                  ),
          ),
        ),
        IconButton(
          tooltip: 'Next song',
          icon: Semantics(
            label: 'Next song',
            button: true,
            child: Icon(Icons.skip_next_rounded,
                size: 48, color: isLoading ? Colors.white24 : Colors.white),
          ),
          onPressed: isLoading
              ? null
              : () {
                  HapticFeedback.mediumImpact();
                  player.nextSong();
                },
        ),
        IconButton(
          icon: Icon(Icons.repeat_rounded,
              color: player.isRepeating
                  ? theme.colorScheme.primary
                  : Colors.white54),
          onPressed: () {
            HapticFeedback.lightImpact();
            player.toggleRepeat();
          },
        ),
      ],
    );
  }

  Widget _buildBottomControls(
      BuildContext context, MusicPlayerProvider player, song) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: Icon(
                _showLyrics ? Icons.lyrics_rounded : Icons.lyrics_outlined,
                color: _showLyrics
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white54,
                size: 24),
            onPressed: () {
              HapticFeedback.lightImpact();
              setState(() => _showLyrics = !_showLyrics);
              _showTranscription = false;
              if (_showLyrics) _fetchLyrics(song.title, song.artist);
            },
          ),
          IconButton(
            icon: Icon(
                _showTranscription
                    ? Icons.translate_rounded
                    : Icons.translate_outlined,
                color: _showTranscription
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white54,
                size: 24),
            onPressed: _isTranscribing
                ? null
                : () {
                    HapticFeedback.lightImpact();
                    _showLyrics = false;
                    setState(() => _showTranscription = !_showTranscription);
                    if (_showTranscription && _transcriptionSegments.isEmpty) {
                      _transcribeSong(song);
                    }
                  },
          ),
          const Spacer(),
          Builder(builder: (context) {
            final downloads = context.watch<DownloadManager>();
            final status = downloads.statusFor(song.id);
            final task = downloads.taskFor(song.id);
            final canDownload = context.watch<AuthProvider>().canDownload;
            if (status == DownloadStatus.queued ||
                status == DownloadStatus.resolving ||
                status == DownloadStatus.downloading) {
              return SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  value: status == DownloadStatus.downloading
                      ? task?.progress
                      : null,
                  strokeWidth: 2,
                  color: Theme.of(context).colorScheme.primary,
                ),
              );
            }
            if (status == DownloadStatus.completed) {
              return IconButton(
                icon: Icon(Icons.download_done_rounded,
                    color: Theme.of(context).colorScheme.primary, size: 24),
                onPressed: null,
              );
            }
            if (!canDownload) return const SizedBox.shrink();
            return IconButton(
              icon: Icon(
                status == DownloadStatus.failed
                    ? Icons.refresh_rounded
                    : Icons.download_rounded,
                color: status == DownloadStatus.failed
                    ? Colors.redAccent
                    : Colors.white54,
                size: 24,
              ),
              onPressed: () {
                HapticFeedback.lightImpact();
                if (status == DownloadStatus.failed) {
                  downloads.retry(song.id);
                } else {
                  downloads.enqueue(song);
                }
              },
            );
          }),
          IconButton(
            icon: const Icon(Icons.playlist_play_rounded,
                size: 28, color: Colors.white54),
            onPressed: () {
              HapticFeedback.lightImpact();
              _showQueueSheet(context, player);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCover(song, bool isLoading) {
    final shadow = BoxShadow(
        color: Colors.black.withValues(alpha: 0.5),
        blurRadius: 40,
        spreadRadius: 2,
        offset: const Offset(0, 10));

    Widget image = Hero(
      tag: 'player_art',
      child: CachedThumb(
        imageUrl: song.imageUrl,
        fallback: Container(
            color: Colors.grey[900],
            child: const Icon(Icons.music_note, size: 80)),
      ),
    );

    if (_coverStyle == 0 || _coverStyle == 1) {
      return AnimatedBuilder(
        animation: _rotationController,
        builder: (_, child) => Transform.rotate(
          angle: _rotationController.value * 2 * 3.14159,
          child: child,
        ),
        child: Container(
          width: 320,
          height: 320,
          decoration:
              BoxDecoration(shape: BoxShape.circle, boxShadow: [shadow]),
          child: ClipOval(
              child: Stack(alignment: Alignment.center, children: [
            if (_coverStyle == 1)
              CustomPaint(
                  painter: _VinylPainter(song.imageUrl), child: Container()),
            SizedBox(
              width: _coverStyle == 1 ? 110 : 320,
              height: _coverStyle == 1 ? 110 : 320,
              child: ClipOval(child: image),
            ),
          ])),
        ),
      );
    }

    return Container(
      width: 320,
      height: 320,
      decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32), boxShadow: [shadow]),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: Stack(alignment: Alignment.center, children: [
          image,
        ]),
      ),
    );
  }

  Widget _buildLyricsView(song) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 20),
          Expanded(
            child: _lyricsLoading
                ? const Center(child: CircularProgressIndicator())
                : _lyrics != null
                    ? ShaderMask(
                        shaderCallback: (rect) {
                          return const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.black,
                              Colors.black,
                              Colors.transparent
                            ],
                            stops: [0.0, 0.1, 0.9, 1.0],
                          ).createShader(rect);
                        },
                        blendMode: BlendMode.dstIn,
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 40),
                            child: Text(
                              _lyrics!,
                              style: const TextStyle(
                                fontSize: 28,
                                height: 1.6,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                                letterSpacing: -0.5,
                              ),
                            ),
                          ),
                        ),
                      )
                    : Center(
                        child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lyrics_outlined,
                              size: 64,
                              color: Colors.white.withValues(alpha: 0.1)),
                          const SizedBox(height: 16),
                          Text(AppLocalizations.of(context)!.playerNoLyrics,
                              style: const TextStyle(
                                  color: Colors.white24,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold)),
                        ],
                      )),
          ),
        ],
      ),
    );
  }

  Widget _buildTranscriptionView(Song song) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 20),
          Row(
            children: [
              Text(AppLocalizations.of(context)!.playerTranscriptionTitle,
                  style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                      color: Colors.white)),
              const Spacer(),
              if (_isTranscribing)
                SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Theme.of(context).colorScheme.primary)),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _transcriptionSegments.isEmpty && !_isTranscribing
                ? Center(
                    child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.translate_outlined,
                          size: 64, color: Colors.white.withValues(alpha: 0.1)),
                      const SizedBox(height: 16),
                      Text(AppLocalizations.of(context)!.playerNoTranscription,
                          style: const TextStyle(
                              color: Colors.white24,
                              fontSize: 18,
                              fontWeight: FontWeight.bold)),
                    ],
                  ))
                : ListView.builder(
                    itemCount: _transcriptionSegments.length,
                    itemBuilder: (context, i) {
                      final seg = _transcriptionSegments[i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 44,
                              child: Text(seg.startLabel,
                                  style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'monospace')),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                seg.text,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    height: 1.5),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  void _showQueueSheet(BuildContext context, MusicPlayerProvider player) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Consumer<MusicPlayerProvider>(
        builder: (ctx, player, _) {
          final l10n = AppLocalizations.of(ctx)!;
          final primary = Theme.of(ctx).colorScheme.primary;
          final queue = player.queue;
          final currentIndex = queue.isEmpty
              ? 0
              : player.currentIndex.clamp(0, queue.length - 1).toInt();
          final current = player.currentSong;
          // Keep already played songs visible in the sheet. The queue used to
          // render only upcoming items, so every previous song seemed to
          // disappear as the current index moved forward.
          final played =
              currentIndex > 0 ? queue.sublist(0, currentIndex) : <Song>[];
          final upcoming = currentIndex + 1 < queue.length
              ? queue.sublist(currentIndex + 1)
              : <Song>[];
          final pendingMix = player.pendingMix;

          Widget imageFor(Song song) => ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: CachedThumb(
                  imageUrl: song.imageUrl,
                  width: 52,
                  height: 52,
                  fallback: Container(
                    color: Colors.white12,
                    child: const Icon(Icons.music_note, color: Colors.white38),
                  ),
                ),
              );

          Widget smallImageFor(Song song) => ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CachedThumb(
                  imageUrl: song.imageUrl,
                  width: 40,
                  height: 40,
                  fallback: Container(
                    color: Colors.white12,
                    child: const Icon(Icons.music_note,
                        color: Colors.white38, size: 20),
                  ),
                ),
              );

          Widget sectionLabel(String label, IconData icon) => Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                child: Row(
                  children: [
                    Icon(icon, size: 16, color: primary),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: TextStyle(
                        color: primary,
                        fontWeight: FontWeight.w900,
                        fontSize: 12,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              );

          return BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: Container(
              height: MediaQuery.of(ctx).size.height * 0.75,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.85),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(40)),
                border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
              ),
              child: Column(
                children: [
                  Container(
                    margin: const EdgeInsets.symmetric(vertical: 16),
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.playerQueue,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 24,
                            ),
                          ),
                        ),
                        Switch(
                          value: player.autoAddSuggestions,
                          onChanged: (_) => player.toggleAutoAddSuggestions(),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.autoAddSimilarSongs,
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (player.isRepeating)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                      child: Row(
                        children: [
                          const Icon(Icons.repeat_rounded,
                              size: 16, color: Colors.white54),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.queueRepeatPaused,
                              style: const TextStyle(
                                  color: Colors.white54, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: ReorderableListView.builder(
                      padding: const EdgeInsets.only(bottom: 40),
                      buildDefaultDragHandles: false,
                      itemCount: upcoming.length,
                      header: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (played.isNotEmpty) ...[
                            sectionLabel(
                                l10n.queuePlayed, Icons.history_rounded),
                            for (final s in played)
                              ListTile(
                                key: ValueKey('played_${s.id}'),
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 2,
                                ),
                                leading: smallImageFor(s),
                                title: Text(
                                  s.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                  ),
                                ),
                                subtitle: Text(
                                  s.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white38,
                                    fontSize: 12,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.replay_rounded,
                                  size: 18,
                                  color: Colors.white24,
                                ),
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  player.playSong(s, fromQueue: true);
                                  Navigator.pop(ctx);
                                },
                              ),
                          ],
                          const Divider(height: 1, color: Colors.white10),
                          if (current != null)
                            ListTile(
                              key: const ValueKey('current_queue_item'),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 24, vertical: 4),
                              leading: imageFor(current),
                              title: Text(
                                current.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: primary,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16),
                              ),
                              subtitle: Text(
                                '${l10n.queueNowPlaying} · ${current.artist}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: primary.withValues(alpha: 0.7),
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              trailing:
                                  Icon(Icons.equalizer_rounded, color: primary),
                            ),
                          if (upcoming.isEmpty && pendingMix.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 32),
                              child: Center(
                                child: Text(
                                  l10n.queueEmpty,
                                  style: const TextStyle(color: Colors.white38),
                                ),
                              ),
                            ),
                        ],
                      ),
                      footer: pendingMix.isEmpty
                          ? null
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Divider(height: 1, color: Colors.white10),
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(24, 20, 24, 8),
                                  child: Row(
                                    children: [
                                      Icon(Icons.auto_awesome_rounded,
                                          size: 16, color: primary),
                                      const SizedBox(width: 8),
                                      Text(
                                        l10n.queueMixPreview,
                                        style: TextStyle(
                                          color: primary,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 12,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                for (final s in pendingMix)
                                  ListTile(
                                    key: ValueKey('pending_${s.id}'),
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 24,
                                      vertical: 2,
                                    ),
                                    leading: smallImageFor(s),
                                    title: Text(
                                      s.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                    subtitle: Text(
                                      s.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white38,
                                        fontSize: 12,
                                      ),
                                    ),
                                    trailing: const Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 16,
                                      color: Colors.white24,
                                    ),
                                  ),
                              ],
                            ),
                      onReorder: (oldIndex, newIndex) {
                        player.reorderQueue(
                          currentIndex + 1 + oldIndex,
                          currentIndex + 1 + newIndex,
                        );
                      },
                      itemBuilder: (context, i) {
                        final s = upcoming[i];
                        return ListTile(
                          key: ValueKey('queue_${s.id}'),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 4),
                          leading: imageFor(s),
                          title: Text(
                            s.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                            ),
                          ),
                          subtitle: Text(
                            s.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white38,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: l10n.queueRemove,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 20,
                                  color: Colors.white38,
                                ),
                                onPressed: () => player.removeFromQueue(s),
                              ),
                              ReorderableDragStartListener(
                                index: i,
                                child: const Icon(
                                  Icons.drag_handle_rounded,
                                  color: Colors.white38,
                                ),
                              ),
                            ],
                          ),
                          onTap: () {
                            HapticFeedback.lightImpact();
                            player.playSong(s, fromQueue: true);
                            Navigator.pop(ctx);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _fmt(Duration d) {
    String p(int n) => n.toString().padLeft(2, '0');
    return '${p(d.inMinutes.remainder(60))}:${p(d.inSeconds.remainder(60))}';
  }
}

class _VinylPainter extends CustomPainter {
  final String imageUrl;
  _VinylPainter(this.imageUrl);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    canvas.drawCircle(center, radius, Paint()..color = const Color(0xFF101010));
    final groovePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.05)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (double r = radius * 0.4; r < radius * 0.95; r += 6) {
      canvas.drawCircle(center, r, groovePaint);
    }
    canvas.drawCircle(
        center, radius * 0.35, Paint()..color = const Color(0xFF151515));
  }

  @override
  bool shouldRepaint(_VinylPainter old) => old.imageUrl != imageUrl;
}
