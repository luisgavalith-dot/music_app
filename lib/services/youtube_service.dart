import "package:music_app/utils/logger.dart";
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
import 'gemini_service.dart';
import 'lastfm_service.dart';
import 'music_metadata_service.dart';
import '../utils/safe_call.dart';
import 'audio_cache_service.dart';
import 'download_service.dart';
import 'music_server_service.dart';
import 'stream_url_cache.dart';

class YouTubeRateLimitException implements Exception {
  const YouTubeRateLimitException();
  @override
  String toString() => 'YouTubeRateLimitException';
}

abstract class YoutubeGateway {
  Future<List<Video>> search(String query, {int limit = 5});
  Future<String> getAudioUrl(String videoId);
  Future<Video> getVideo(String videoId);
  Future<({String playlistTitle, List<Video> videos})> getPlaylistVideos(String playlistId);
}

class YoutubeExplodeGateway implements YoutubeGateway {
  late YoutubeExplode _yt;
  late YoutubeHttpClient _ytHttpClient;

  YoutubeHttpClient get ytHttpClient => _ytHttpClient;

  YoutubeExplodeGateway({YoutubeExplode? yt}) {
    _ytHttpClient = YoutubeHttpClient();
    _yt = yt ?? YoutubeExplode(httpClient: _ytHttpClient);
  }

  @override
  Future<List<Video>> search(String query, {int limit = 5}) async {
    final results = await _yt.search.search(query);
    return results.take(limit).toList();
  }

  @override
  Future<String> getAudioUrl(String videoId) async {
    // null = android default (only client reliably returning streams currently)
    final clientSets = <List<YoutubeApiClient>?>[
      null, // android default — must be first
      [YoutubeApiClient.ios, YoutubeApiClient.androidVr],
      [YoutubeApiClient.tv, YoutubeApiClient.safari],
    ];
    Object? lastError;
    for (int attempt = 0; attempt < clientSets.length; attempt++) {
      try {
        final manifest = await _yt.videos.streamsClient
            .getManifest(videoId, ytClients: clientSets[attempt])
            .timeout(const Duration(seconds: 80));
        final streams = manifest.audioOnly
            .where((s) => s.codec.mimeType.startsWith('audio/'))
            .toList();
        if (streams.isEmpty) {
          lastError = Exception('No audio streams for $videoId (attempt ${attempt + 1})');
          continue;
        }
        final aac = streams
            .where((s) => s.codec.mimeType.contains('mp4a') || s.container.name == 'mp4')
            .toList();
        final picked = aac.isNotEmpty
            ? (aac..sort((a, b) => b.bitrate.compareTo(a.bitrate))).first
            : (streams..sort((a, b) => b.bitrate.compareTo(a.bitrate))).first;
        return picked.url.toString();
      } catch (e) {
        if (e.toString().contains('RequestLimitExceeded')) {
          try { _yt.close(); } catch (_) {}
          _yt = YoutubeExplode();
          throw const YouTubeRateLimitException();
        }
        lastError = e;
        if (attempt < clientSets.length - 1) {
          try { _yt.close(); } catch (_) {}
          _yt = YoutubeExplode();
        }
      }
    }
    throw lastError ?? Exception('getAudioUrl: all clients failed for $videoId');
  }

  /// Returns the best audio [StreamInfo] for [videoId].
  /// Use [getStream] to fetch bytes — the library handles rqh=1 correctly.
  Future<AudioStreamInfo> getAudioStreamInfo(String videoId) async {
    final manifest = await _yt.videos.streamsClient
        .getManifest(videoId)
        .timeout(const Duration(seconds: 80));
    final streams = manifest.audioOnly
        .where((s) => s.codec.mimeType.startsWith('audio/'))
        .toList();
    if (streams.isEmpty) throw Exception('No audio streams for $videoId');
    final aac = streams
        .where((s) => s.codec.mimeType.contains('mp4a') || s.container.name == 'mp4')
        .toList();
    return aac.isNotEmpty
        ? (aac..sort((a, b) => b.bitrate.compareTo(a.bitrate))).first
        : (streams..sort((a, b) => b.bitrate.compareTo(a.bitrate))).first;
  }

  /// Streams audio bytes for [streamInfo] using the library's own HTTP client.
  Stream<List<int>> getStream(AudioStreamInfo streamInfo, {int start = 0}) =>
      _ytHttpClient.getStream(streamInfo, streamClient: _yt.videos.streamsClient, start: start);

  @override
  Future<Video> getVideo(String videoId) => _yt.videos.get(videoId);

  @override
  Future<({String playlistTitle, List<Video> videos})> getPlaylistVideos(
      String playlistId) async {
    final playlist = await _yt.playlists.get(playlistId);
    final videos = await _yt.playlists.getVideos(playlistId).toList();
    return (playlistTitle: playlist.title, videos: videos);
  }
}

int _titleScore(String title) {
  int score = 0;
  if (title.contains(' - ')) score += 10;           
  if (!title.contains('(')) score += 3;             
  if (!title.contains('[')) score += 2;             
  if (RegExp(r'^[A-Za-záéíóúÁÉÍÓÚñÑüÜ\s\-]+$').hasMatch(title)) score += 2; 
  score -= (title.length / 20).floor();             
  return score;
}

List<Song> _deduplicateSongs(List<Song> songs) {
  final Map<String, Song> best = {};
  for (final song in songs) {
    final titlePart = song.title.contains(' - ')
        ? song.title.split(' - ').last.trim().toLowerCase()
        : song.title.toLowerCase();
    final key = '${titlePart}|${song.artist.toLowerCase()}'
        .replaceAll(RegExp(r'[^a-z0-9áéíóúñü|]'), '').trim();
    if (!best.containsKey(key) || _titleScore(song.title) > _titleScore(best[key]!.title)) {
      best[key] = song;
    }
  }
  return best.values.toList();
}

class YouTubeService {
  final YoutubeGateway _gateway;
  final http.Client _httpClient;
  final GeminiService _gemini;
  final MusicMetadataService _musicMetadata;
  final AudioCacheService _audioCache = AudioCacheService();
  final MusicServerService _server;
  final StreamUrlCache _streamUrlCache = StreamUrlCache();
  late final DownloadService _downloadService;

  YouTubeService({YoutubeGateway? gateway, http.Client? httpClient, GeminiService? gemini, MusicMetadataService? musicMetadata, LastFmService? lastFm, DownloadService? downloadService, MusicServerService? server})
      : _gateway = gateway ?? YoutubeExplodeGateway(),
        _httpClient = httpClient ?? http.Client(),
        _gemini = gemini ?? GeminiService(),
        _musicMetadata = musicMetadata ?? MusicMetadataService(),
        _server = server ?? MusicServerService() {
    _downloadService = downloadService ?? DownloadService();
  }

  Future<Song> _videoToSong(Video video, {String album = '', SongType type = SongType.song}) async {
    // New songs from YouTube fallback: derive title/artist from raw title via
    // music metadata APIs (Apple Music → Deezer → MusicBrainz), falling back
    // to Gemini AI, then raw title. Raw title preserved in originalName.
    final rawTitle = video.title ?? '';

    String title = rawTitle;
    String artist = '';
    DateTime? releaseDate;

    // 1. Try music metadata APIs (Apple Music → Deezer → MusicBrainz)
    try {
      final metadata = await _musicMetadata.getSongMetadata(rawTitle);
      if (metadata != null && (metadata.title.isNotEmpty || metadata.artist.isNotEmpty)) {
        title = metadata.title.isNotEmpty ? metadata.title : rawTitle;
        artist = metadata.artist;
        releaseDate = metadata.releaseDate != null
            ? DateTime.tryParse(metadata.releaseDate!)
            : null;
      }
    } catch (e) {
      rlog('[YouTubeService] music metadata error for "$rawTitle": $e');
    }

    // 2. Fall back to Gemini AI text parsing
    if (title == rawTitle && artist.isEmpty) {
      try {
        final info = await _gemini.extractSongInfo(rawTitle);
        if (info.title.isNotEmpty) title = info.title;
        if (info.artist.isNotEmpty) artist = info.artist;
      } catch (e) {
        rlog('[YouTubeService] Gemini extractSongInfo error for "$rawTitle": $e');
      }
    }

    // 3. Fall back to raw title with basic cleaning
    if (title == rawTitle) {
      final cleaned = rawTitle
          .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
          .replaceAll(RegExp(r'official|video|audio|lyrics|hd|4k|letra', caseSensitive: false), '')
          .trim();
      if (cleaned.isNotEmpty) title = cleaned;
    }

    return Song(
      id: video.id.value,
      title: title,
      artist: artist,
      album: album,
      imageUrl: video.thumbnails.highResUrl,
      originalName: rawTitle,
      audioUrl: '',
      duration: video.duration ?? Duration.zero,
      type: type,
      releaseDate: releaseDate,
    );
  }

  /// The YoutubeHttpClient used internally — reuse for stream playback so that
  /// rqh=1 URLs are fetched with the same session that generated them.
  YoutubeHttpClient? get ytHttpClient =>
      _gateway is YoutubeExplodeGateway ? (_gateway as YoutubeExplodeGateway).ytHttpClient : null;

  Future<MusicSearchResult> searchSongs(String query, {bool force = false}) =>
      safeCall(() async {
        final result = await _server.searchSongs(query, force: force);
        if (!result.isEmpty) return result;

        final videos = await _gateway.search(query, limit: 30);
        // Simple heuristic for type in basic search
        final songs = _deduplicateSongs(await Future.wait(videos.map((v) async {
          var type = SongType.song;
          if (v.duration != null && v.duration!.inMinutes > 15) type = SongType.mix;
          return _videoToSong(v, type: type);
        })));

        return MusicSearchResult(songs: songs);
      }, const MusicSearchResult(), tag: 'YouTubeService.searchSongs');

  Future<String> getAudioUrl(String videoId) async {
    try {
      return await _gateway.getAudioUrl(videoId);
    } on YouTubeRateLimitException {
      rethrow;
    } catch (e) {
      rlog('[YouTubeService.getAudioUrl] Error for $videoId: $e');
      return '';
    }
  }

  /// Returns the best [AudioStreamInfo] + a stream factory fetched by
  /// youtube_explode_dart's own HTTP client — the only method that correctly
  /// handles rqh=1/svpuc=1 signed URLs.
  Future<({AudioStreamInfo info, Stream<List<int>> Function(int start) stream})?> getAudioStreamInfo(String videoId) async {
    if (_gateway is! YoutubeExplodeGateway) return null;
    final gw = _gateway as YoutubeExplodeGateway;
    try {
      final info = await gw.getAudioStreamInfo(videoId);
      return (
        info: info,
        stream: (int start) => gw.getStream(info, start: start),
      );
    } catch (e) {
      rlog('[YouTubeService.getAudioStreamInfo] Error for $videoId: $e');
      return null;
    }
  }

  Future<List<Song>> generatePlaylist(Song song, {String? search}) =>
      safeCall(() => _server.generatePlaylist(
            song.serverId.isNotEmpty ? song.serverId : song.id,
            limit: 30,
            search: search,
          ), [], tag: 'YouTubeService.generatePlaylist');

  Future<List<Song>> getTrendingMusic() =>
      safeCall(() async {
        final serverSongs = await _server.getTrending(limit: 20);
        // Filter out songs with empty titles (from before AI cleanup was added)
        final validSongs = serverSongs.where((s) => s.title.isNotEmpty).toList();
        if (validSongs.isNotEmpty) return validSongs;
        final videos = await _gateway.search('trending music', limit: 20);
        return _deduplicateSongs(await Future.wait(videos.map((v) => _videoToSong(v))));
      }, [], tag: 'YouTubeService.getTrendingMusic');

  Future<List<Song>> getPlaylistSongs(String playlistId) =>
      safeCall(() async {
        final result = await _gateway.getPlaylistVideos(playlistId);
        return await Future.wait(result.videos.map((v) => _videoToSong(v, album: result.playlistTitle)));
      }, [], tag: 'YouTubeService.getPlaylistSongs');

  Future<bool> testYouTubeConnectivity() =>
      safeCall(() async => (await _httpClient.get(Uri.parse('https://www.youtube.com'))).statusCode == 200, false);

  // DISABLED: song name improve via Gemini prompt — original kept as a copy:
  //   Future<SongMetadata?> getMetadata(String title) => _gemini.getSongMetadata(title);
  Future<SongMetadata?> getMetadata(String title) async => null;

  Future<List<Song>> searchByQuery(String query, {int maxResults = 20}) =>
      safeCall(() async {
        final videos = await _gateway.search(query, limit: maxResults);
        return _deduplicateSongs(await Future.wait(videos.map((v) => _videoToSong(v))));
      }, [], tag: 'YouTubeService.searchByQuery');

  Future<List<Song>> getSuggestedSongs(String videoId, {int maxResults = 5, String? knownTitle}) =>
      safeCall(() async {
        final title = knownTitle ?? (await _gateway.getVideo(videoId)).title;
        // DISABLED: song name improve via Gemini prompt — original kept as a copy:
        //   final metadata = await _gemini.getSongMetadata(title);
        //   final query = metadata?.randomQuery() ?? _extractSearchQuery(title, '');
        final query = _extractSearchQuery(title, '');
        final videos = await _gateway.search(query, limit: maxResults + 3);
        return await Future.wait(videos
            .where((v) => v.id.value != videoId)
            .take(maxResults)
            .map((v) => _videoToSong(v)));
      }, [], tag: 'YouTubeService.getSuggestedSongs');

  String _extractSearchQuery(String title, String channelAuthor) {
    final cleaned = title
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .replaceAll(RegExp(r'official|video|audio|lyrics|hd|4k|ft\.?|feat\.?', caseSensitive: false), '')
        .trim();
    if (cleaned.contains(' - ')) {
      final parts = cleaned.split(' - ');
      final artist = parts.first.trim();
      return artist.isNotEmpty ? '$artist music' : cleaned;
    }
    final words = cleaned.split(' ').where((w) => w.isNotEmpty).take(4).join(' ');
    return words.isNotEmpty ? words : channelAuthor;
  }

  Future<List<Song>> getSuggestionsFromHistory(List<Song> likedSongs, {int maxResults = 10}) {
    // Filter out songs with empty artist (from before AI metadata cleanup)
    final validLikedSongs = likedSongs.where((s) => s.artist.isNotEmpty).toList();
    if (validLikedSongs.isEmpty) return Future.value([]);
    return safeCall(() async {
      final artistCount = <String, int>{};
      for (final s in validLikedSongs) {
        artistCount[s.artist] = (artistCount[s.artist] ?? 0) + 1;
      }
      final topArtists = (artistCount.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .map((e) => e.key)
          .take(3)
          .toList();
      final likedIds = likedSongs.map((s) => s.id).toSet();
      final results = <Song>[];
      for (final artist in topArtists) {
        final limit = (maxResults / topArtists.length).ceil();
        // 1. Server search (InnerTube from Cloud Run) — its parser doesn't
        //    choke on livestream view counts like youtube_explode does.
        try {
          final serverResult = await _server.searchSongs('$artist music');
          final songs = serverResult.songs
              .where((s) => !likedIds.contains(s.id))
              .take(limit)
              .toList();
          if (songs.isNotEmpty) {
            results.addAll(songs);
            continue;
          }
        } catch (e) {
          rlog('[YouTubeService.getSuggestionsFromHistory] server search "$artist" failed: $e');
        }

        // 2. Fallback: device-side youtube_explode. Throws FormatException
        //    when a result is a past livestream; retry with a safer query.
        final queries = ['$artist music', '$artist best songs'];
        bool succeeded = false;
        for (final query in queries) {
          try {
            final videos = await _gateway.search(query, limit: limit + 2);
            results.addAll(
              await Future.wait(
                videos.where((v) => !likedIds.contains(v.id.value)).take(limit).map((v) => _videoToSong(v)),
              ),
            );
            succeeded = true;
            break;
          } catch (e) {
            rlog('[YouTubeService.getSuggestionsFromHistory] search "$query" failed: $e');
          }
        }
        if (!succeeded) rlog('[YouTubeService.getSuggestionsFromHistory] all queries failed for "$artist", skipping');
      }
      return (results..shuffle()).take(maxResults).toList();
    }, [], tag: 'YouTubeService.getSuggestionsFromHistory');
  }

  Future<String> getPlayableAudioPath(String videoId, {String serverId = '', Song? song}) async {
    final downloadedPath = await _downloadService.getDownloadedPathById(videoId);
    if (downloadedPath != null) {
      return downloadedPath;
    }

    // On Android, return a marker URL for the YouTube IFrame WebView player.
    // The AudioPlayerHandler recognizes the `yt:` prefix and routes to WebView.
    // This bypasses rqh=1/PO-token restrictions entirely.
    if (defaultTargetPlatform == TargetPlatform.android) {
      return 'yt:$videoId';
    }

    if (song != null && song.hasValidStreamUrl) {
      return song.streamUrl!;
    }
    final cachedUrl = await _streamUrlCache.get(videoId);
    if (cachedUrl != null) {
      song?.streamUrl = cachedUrl;
      return cachedUrl;
    }
    String? url;
    final serverUrl = await _server.getStreamUrl(videoId);
    if (serverUrl.isNotEmpty) {
      url = serverUrl;
    } else {
      final cachedPath = await _audioCache.getCachedAudioPath(videoId);
      if (cachedPath != null) return cachedPath;
      try {
        url = await getAudioUrl(videoId);
      } catch (e) {
        rlog('[YouTubeService] getAudioUrl failed for $videoId: $e');
      }
    }
    if (url != null && url.isNotEmpty) {
      final expiry = _extractExpiry(url);
      await _streamUrlCache.put(videoId, url, expiry);
      song?.streamUrl = url;
      song?.streamUrlExpiresAt = expiry;
      if (serverUrl.isEmpty) {
        final isMix = song != null && song.serverId.isEmpty;
        _server.pushStreamUrl(isMix ? videoId : serverId, url, isMix: isMix);
      }
      return url;
    }
    return '';
  }

  DateTime _extractExpiry(String url) {
    final expire = Uri.parse(url).queryParameters['expire'];
    if (expire != null) return DateTime.fromMillisecondsSinceEpoch(int.parse(expire) * 1000, isUtc: true);
    return DateTime.now().toUtc().add(const Duration(hours: 6));
  }

  void cacheAudioInBackground(String videoId, String url) {
    // `yt:` marker URLs are WebView-playback markers, not real stream URLs.
    if (url.startsWith('yt:')) return;
    _audioCache.cacheFromUrl(videoId, url);
  }

  Future<void> clearStreamUrlCache(String videoId) async {
    await _streamUrlCache.remove(videoId);
  }

  void dispose() {}
}
