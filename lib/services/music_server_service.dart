import "package:music_app/utils/logger.dart";
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/music_models.dart';
import '../models/user_profile.dart';
import '../models/vibe.dart';
import 'api_service.dart';
import 'music_metadata_service.dart';

class NextSongsResult {
  final List<Song> songs;
  final String source;

  const NextSongsResult({
    this.songs = const [],
    this.source = 'none',
  });
}

class MusicServerService {
  final ApiService _api;
  final MusicMetadataService _musicMetadata;

  String get baseUrl => ApiService.baseUrl;

  MusicServerService({
    http.Client? client,
    MusicMetadataService? musicMetadata,
    ApiService? api,
  })  : _api = api ?? ApiService(client: client),
        _musicMetadata = musicMetadata ?? MusicMetadataService();

  Future<MusicSearchResult> searchSongs(String query,
      {bool force = false}) async {
    try {
      var path = '/songs/search-youtube?query=${Uri.encodeComponent(query)}';
      if (force) path += '&force=true';
      final data = await _api.get(path);

      return MusicSearchResult(
        songs: await _mapSongs(data['songs'] as List? ?? []),
        mixes: await _mapSongs(data['mixes'] as List? ?? []),
        videos: await _mapSongs(data['videos'] as List? ?? []),
        artists: ((data['artists'] as List?) ?? [])
            .map((a) => a.toString())
            .toList(),
        playlists: ((data['playlists'] as List?) ?? [])
            .whereType<Map<String, dynamic>>()
            .map(SearchPlaylist.fromJson)
            .toList(),
        hasMoreSongs: data['hasMore'] as bool? ?? false,
      );
    } catch (e) {
      rlog('[MusicServer] search error: $e');
      return const MusicSearchResult();
    }
  }

  static const _trendingCacheKey = 'server_trending_cache';

  Future<List<Song>> getTrending(
      {int limit = 20, List<String> genres = const []}) async {
    var path = '/songs/trending?limit=$limit';
    if (genres.isNotEmpty) path += '&genres=${genres.join(',')}';

    try {
      final data = await _api.get(path);
      final List songsData =
          data is List ? data : (data['songs'] as List? ?? []);
      final result = await _mapSongs(songsData);

      // Save to cache for offline use
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_trendingCacheKey, jsonEncode(songsData));

      return result;
    } catch (e) {
      rlog('[MusicServer] trending error: $e');
      return getCachedTrending();
    }
  }

  Future<List<Song>> getCachedTrending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_trendingCacheKey);
      if (raw != null) {
        final List data = jsonDecode(raw);
        return await _mapSongs(data);
      }
    } catch (_) {}
    return [];
  }

  static const _suggestionsCacheKey = 'server_search_suggestions';

  Future<List<String>> getSearchSuggestions() async {
    try {
      final data = await _api.get('/songs/searches');
      final list = (data is List ? data : data['searches'] as List? ?? [])
          .map((e) => e.toString())
          .toList();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_suggestionsCacheKey, list.cast<String>());
      return list.cast<String>();
    } catch (_) {
      return getCachedSearchSuggestions();
    }
  }

  Future<List<String>> getCachedSearchSuggestions() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_suggestionsCacheKey) ?? [];
  }

  Future<String> getStreamUrl(String videoId) async {
    try {
      final data = await _api.get('/songs/$videoId/stream-url');
      return data['streamUrl'] as String? ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> pushStreamUrl(String id, String streamUrl,
      {bool isMix = false}) async {
    if (id.isEmpty || streamUrl.isEmpty) return;
    try {
      final expireMatch = RegExp(r'expire=(\d+)').firstMatch(streamUrl);
      final expiresAt = expireMatch != null
          ? DateTime.fromMillisecondsSinceEpoch(
                  int.parse(expireMatch.group(1)!) * 1000)
              .toUtc()
              .toIso8601String()
          : DateTime.now()
              .add(const Duration(hours: 6))
              .toUtc()
              .toIso8601String();

      final path =
          isMix ? '/songs/mixes/$id/stream-url' : '/songs/$id/stream-url';
      await _api
          .post(path, body: {'streamUrl': streamUrl, 'expiresAt': expiresAt});
    } catch (e) {
      rlog('[MusicServer] pushStreamUrl error: $e');
    }
  }

  Future<List<Song>> generatePlaylist(String id,
      {int limit = 30, String? search, bool genreFirst = false}) async {
    var path = '/songs/$id/generate-playlist?limit=$limit';
    if (search != null && search.isNotEmpty) {
      path += '&search=${Uri.encodeComponent(search)}';
    }
    if (genreFirst) path += '&genreFirst=true';

    try {
      // Fresh generation runs a YouTube search + Gemini classification —
      // ~14s server-side. The default 15s ApiService timeout made this
      // fail most of the time, killing both the manual-pick auto-playlist
      // and the post-playlist genre radio.
      final data = await _api.get(path, timeout: const Duration(seconds: 40));
      final List songs = data is List ? data : (data['songs'] as List? ?? []);
      return await _mapSongs(songs);
    } catch (e) {
      rlog('[MusicServer] generate-playlist error: $e');
      return [];
    }
  }

  Future<List<Song>> getRelatedSongs(String videoId, {int limit = 25}) async {
    try {
      // Full pipeline server-side (Gemini + Last.fm + Firestore) — allow
      // the same generous window as generatePlaylist.
      final data = await _api.get('/songs/$videoId/related?limit=$limit',
          timeout: const Duration(seconds: 40));
      final List songs = data is List ? data : (data['songs'] as List? ?? []);
      return await _mapSongs(songs);
    } catch (e) {
      rlog('[MusicServer] related error: $e');
      return [];
    }
  }

  /// Server-selected continuation batch for the player's up-next queue.
  ///
  /// Unlike the older helper methods this lets failures propagate so the
  /// caller can distinguish "no more songs" from "the server is unavailable".
  Future<NextSongsResult> getNextSongs(
    String videoId, {
    List<String> excludeIds = const [],
    int limit = 15,
    int minDurationSeconds = 60,
    int maxDurationSeconds = 600,
    int maxPerArtist = 2,
    String? seedTitle,
    String? seedArtist,
    List<String>? seedGenres,
    int? seedReleaseYear,
  }) async {
    final data = await _api.post(
      '/songs/$videoId/next',
      body: {
        'excludeIds': excludeIds,
        'limit': limit,
        'minDurationSeconds': minDurationSeconds,
        'maxDurationSeconds': maxDurationSeconds,
        'maxPerArtist': maxPerArtist,
        if (seedTitle != null) 'seedTitle': seedTitle,
        if (seedArtist != null) 'seedArtist': seedArtist,
        if (seedGenres != null) 'seedGenres': seedGenres,
        if (seedReleaseYear != null) 'seedReleaseYear': seedReleaseYear,
      },
      timeout: const Duration(seconds: 40),
    );
    final List songs = data is List ? data : (data['songs'] as List? ?? []);
    return NextSongsResult(
      songs: await _mapSongs(songs),
      source: data is Map ? (data['source']?.toString() ?? 'none') : 'none',
    );
  }

  // ── Vibes ──────────────────────────────────────────────────────────────────

  static const _vibesCacheKey = 'server_vibes_cache';

  Future<List<Vibe>> getVibes() async {
    try {
      final List data = await _api.get('/vibes');
      final vibes =
          data.map((v) => Vibe.fromJson(v as Map<String, dynamic>)).toList();

      // Save to cache
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_vibesCacheKey, jsonEncode(data));

      return vibes;
    } catch (e) {
      rlog('[MusicServer] getVibes error: $e');
      return getCachedVibes();
    }
  }

  Future<List<Vibe>> getCachedVibes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_vibesCacheKey);
      if (raw != null) {
        final List data = jsonDecode(raw);
        return data
            .map((v) => Vibe.fromJson(v as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
    return availableVibes; // Hardcoded fallback if nothing in cache
  }

  // ── AI Vibes (Fast Mode) ───────────────────────────────────────────────────

  Future<List<Song>> fetchAIVibe({
    required String vibeId,
    String? subCategoryId,
    required UserProfile profile,
  }) async {
    final now = DateTime.now();
    final payload = {
      'vibeId': vibeId,
      'subCategoryId': subCategoryId,
      'birthYear': profile.birthYear,
      'genres': profile.favoriteGenres,
      'localTime': now.toIso8601String(),
      'dayOfWeek': _getDayName(now.weekday),
    };

    rlog('[MusicServer] Requesting AI Vibe: $vibeId');
    try {
      // AI generation involves LLM processing and searches, so we use a longer timeout (60s)
      final data = await _api.post('/vibe/generate',
          body: payload, timeout: const Duration(seconds: 60));

      // Handle cases where the response is a direct List or a Map containing a 'songs' key
      final List songsData =
          data is List ? data : (data['songs'] as List? ?? []);
      return await _mapSongs(songsData);
    } catch (e) {
      rlog('[MusicServer] AI Vibe error: $e');
      return [];
    }
  }

  String _getDayName(int weekday) {
    switch (weekday) {
      case DateTime.monday:
        return 'Monday';
      case DateTime.tuesday:
        return 'Tuesday';
      case DateTime.wednesday:
        return 'Wednesday';
      case DateTime.thursday:
        return 'Thursday';
      case DateTime.friday:
        return 'Friday';
      case DateTime.saturday:
        return 'Saturday';
      case DateTime.sunday:
        return 'Sunday';
      default:
        return '';
    }
  }

  // ── Find Alternative ────────────────────────────────────────────────────────

  Future<Song?> findAlternative(String videoId) async {
    try {
      final data = await _api.post('/songs/$videoId/find-alternative',
          timeout: const Duration(seconds: 15));
      final songData = data is Map<String, dynamic> ? data : null;
      if (songData == null || songData.isEmpty) return null;
      return (await _mapSongs([songData])).firstOrNull;
    } catch (e) {
      rlog('[MusicServer] findAlternative error: $e');
      return null;
    }
  }

  // ── Songs ──────────────────────────────────────────────────────────────────

  /// Fetches the tracks of a YouTube playlist (from search results) as songs.
  /// Unknown videos come back with empty title/artist — they still play.
  Future<List<Song>> getPlaylistTracks(String playlistId,
      {int limit = 50}) async {
    try {
      final data = await _api.get(
          '/songs/playlists/$playlistId/tracks?limit=$limit',
          timeout: const Duration(seconds: 20));
      return await _mapSongs(data as List? ?? []);
    } catch (e) {
      rlog('[MusicServer] getPlaylistTracks error: $e');
      return [];
    }
  }

  /// Fetches the signed-in user's server-side download list and resolves each
  /// song id to a full [Song]. Songs that no longer exist on the server are
  /// skipped. Returns an empty list without a signed-in user or on failure
  /// (restore is best-effort and must never break startup).
  Future<List<Song>> restoreDownloads() async {
    try {
      final data = await _api.get('/users/me/downloads',
          timeout: const Duration(seconds: 15));
      final ids =
          (data is List) ? data : (data['downloadedSongs'] as List? ?? []);
      final songs = <Song>[];
      for (final id in ids) {
        if (id is! String || id.isEmpty) continue;
        try {
          final songData = await _api.get('/songs/$id',
              timeout: const Duration(seconds: 15));
          if (songData is Map<String, dynamic> && songData.isNotEmpty) {
            final mapped = await _mapSongs([songData]);
            if (mapped.isNotEmpty) songs.add(mapped.first);
          }
        } catch (e) {
          rlog('[MusicServer] restoreDownloads: skipping song $id: $e');
        }
      }
      return songs;
    } catch (e) {
      rlog('[MusicServer] restoreDownloads error: $e');
      return [];
    }
  }

  Future<List<Song>> _mapSongs(List songs) async {
    final raw = songs
        .map((s) => Song(
              id: (s['youtubeId'] ?? s['videoId'] ?? '') as String,
              serverId: (s['id'] ?? '') as String,
              title: (s['title'] ?? 'Unknown Title') as String,
              artist: (s['artistName'] ?? s['author'] ?? 'Unknown Artist')
                  as String,
              album: (s['album'] ?? '') as String,
              imageUrl: (s['thumbnailUrl'] ?? '') as String,
              originalName: (s['originalName'] ?? s['title'] ?? 'Unknown Title')
                  as String,
              audioUrl: '',
              duration:
                  Duration(seconds: (s['duration'] as num?)?.toInt() ?? 0),
              genres: List<String>.from(s['genres'] ?? s['tags'] ?? []),
              streamUrl: s['streamUrl'] as String?,
              streamUrlExpiresAt: s['streamUrlExpiresAt'] != null
                  ? DateTime.tryParse(s['streamUrlExpiresAt'] as String)
                  : null,
              releaseDate: s['releaseDate'] != null
                  ? DateTime.tryParse(s['releaseDate'] as String)
                  : null,
            ))
        .toList();
    // Enrich songs that are missing title/artist using metadata APIs + Gemini.
    return await Future.wait(raw.map((s) => _musicMetadata.enrichIfNeeded(s)));
  }
}
