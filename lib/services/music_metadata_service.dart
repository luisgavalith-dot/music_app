import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:music_app/utils/logger.dart';
import 'gemini_service.dart';

/// Tamplay-style song metadata lookup using public music APIs.
///
/// Queries Apple Music/iTunes, Deezer, and MusicBrainz in sequence to
/// identify songs from raw YouTube titles and return official names,
/// artists, albums, and cover art.
class MusicMetadataService {
  static const _appleMusicEndpoint = 'https://itunes.apple.com/search';
  static const _deezerEndpoint = 'https://api.deezer.com/search';
  static const _musicBrainzEndpoint = 'https://musicbrainz.org/ws/2/recording';

  final http.Client _client;
  MusicMetadataService({http.Client? client}) : _client = client ?? http.Client();

  /// Resolve song metadata from a raw YouTube video title.
  ///
  /// Queries Apple Music first, then Deezer, then MusicBrainz.
  /// Returns null if no match is found.
  Future<SongMetadata?> getSongMetadata(String rawTitle) async {
    // Try Apple Music first
    try {
      final result = await _searchAppleMusic(rawTitle);
      if (result != null) {
        rlog('[MusicMetadata] Apple Music match: "${result.title}" - ${result.artist}');
        return result;
      }
    } catch (e) {
      rlog('[MusicMetadata] Apple Music error: $e');
    }

    // Try Deezer
    try {
      final result = await _searchDeezer(rawTitle);
      if (result != null) {
        rlog('[MusicMetadata] Deezer match: "${result.title}" - ${result.artist}');
        return result;
      }
    } catch (e) {
      rlog('[MusicMetadata] Deezer error: $e');
    }

    // Try MusicBrainz
    try {
      final result = await _searchMusicBrainz(rawTitle);
      if (result != null) {
        rlog('[MusicMetadata] MusicBrainz match: "${result.title}" - ${result.artist}');
        return result;
      }
    } catch (e) {
      rlog('[MusicMetadata] MusicBrainz error: $e');
    }

    return null;
  }

  // ──────────────────────────────────────────────────────────────────────
  // Apple Music / iTunes Search API
  // ──────────────────────────────────────────────────────────────────────

  Future<SongMetadata?> _searchAppleMusic(String query) async {
    final url = Uri.parse(
      '$_appleMusicEndpoint?term=${Uri.encodeComponent(query)}&limit=10&entity=song',
    );
    final response = await _client.get(url).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;

    final data = jsonDecode(response.body);
    final results = data['results'] as List?;
    if (results == null || results.isEmpty) return null;

    // Pick the best match: prefer exact-ish title match
    SongMetadata? best;
    for (final item in results) {
      final trackName = (item['trackName'] ?? '').toString();
      final artistName = (item['artistName'] ?? '').toString();
      final collectionName = (item['collectionName'] ?? '').toString();
      final artwork = (item['artworkUrl100'] ?? '').toString();

      if (trackName.isEmpty && artistName.isEmpty) continue;

      final candidate = SongMetadata(
        artist: artistName,
        title: trackName,
        genre: (item['primaryGenreName'] ?? '').toString(),
        isMix: false,
        suggestedQueries: [],
        album: collectionName,
        imageUrl: artwork.replaceAll('100x100bb', '600x600bb'), // higher-res cover
      );

      // Prefer results where the title contains a significant part of the query
      if (_isGoodMatch(query, trackName, artistName)) {
        return candidate;
      }
      best ??= candidate;
    }
    return best;
  }

  // ──────────────────────────────────────────────────────────────────────
  // Deezer Search API
  // ──────────────────────────────────────────────────────────────────────

  Future<SongMetadata?> _searchDeezer(String query) async {
    final url = Uri.parse('$_deezerEndpoint?q=${Uri.encodeComponent(query)}&limit=10');
    final response = await _client.get(url).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;

    final data = jsonDecode(response.body);
    final results = data['data'] as List?;
    if (results == null || results.isEmpty) return null;

    SongMetadata? best;
    for (final item in results) {
      final title = (item['title'] ?? '').toString();
      final artist = (item['artist']?['name'] ?? '').toString();
      final album = (item['album']?['title'] ?? '').toString();
      final cover = (item['album']?['cover_medium'] ?? '').toString();

      if (title.isEmpty && artist.isEmpty) continue;

      final candidate = SongMetadata(
        artist: artist,
        title: title,
        genre: '',
        isMix: false,
        suggestedQueries: [],
        album: album,
        imageUrl: cover,
      );

      if (_isGoodMatch(query, title, artist)) {
        return candidate;
      }
      best ??= candidate;
    }
    return best;
  }

  // ──────────────────────────────────────────────────────────────────────
  // MusicBrainz Recording Search
  // ──────────────────────────────────────────────────────────────────────

  Future<SongMetadata?> _searchMusicBrainz(String query) async {
    final url = Uri.parse(
      '$_musicBrainzEndpoint?query=${Uri.encodeComponent(query)}&fmt=json&limit=10',
    );
    final response = await _client.get(
      url,
      headers: {'User-Agent': 'Tamplay/1.0 ( https://tamplay.patriciotamez2.workers.dev )'},
    ).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;

    final data = jsonDecode(response.body);
    final recordings = data['recordings'] as List?;
    if (recordings == null || recordings.isEmpty) return null;

    SongMetadata? best;
    for (final item in recordings) {
      final title = (item['title'] ?? '').toString();
      final artistCredit = item['artist-credit'] as List?;
      String artistName = '';
      if (artistCredit != null && artistCredit.isNotEmpty) {
        artistCredit.first;
        artistName = (artistCredit.first!['artist']?['name'] ?? '').toString();
      }
      final releases = item['release-list'] as List?;
      String album = '';
      if (releases != null && releases.isNotEmpty) {
        releases.first;
        album = (releases.first!['title'] ?? '').toString();
      }

      if (title.isEmpty && artistName.isEmpty) continue;

      final candidate = SongMetadata(
        artist: artistName,
        title: title,
        genre: '',
        isMix: false,
        suggestedQueries: [],
        album: album,
        imageUrl: '', // MusicBrainz doesn't directly provide cover art URLs
      );

      if (_isGoodMatch(query, title, artistName)) {
        return candidate;
      }
      best ??= candidate;
    }
    return best;
  }

  /// Heuristic: prefer results where the title contains a significant
  /// portion of the query words.
  bool _isGoodMatch(String query, String title, String artist) {
    final qWords = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final tLower = title.toLowerCase();
    final aLower = artist.toLowerCase();

    if (qWords.isEmpty) return true;

    int matches = 0;
    for (final word in qWords) {
      if (tLower.contains(word) || aLower.contains(word)) matches++;
    }
    return matches >= qWords.length ~/ 2; // at least half the words match
  }
}