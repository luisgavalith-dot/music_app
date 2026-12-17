import "package:music_app/utils/logger.dart";
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';

class SongMetadata {
  final String artist;
  final String title;
  final String album;
  final String genre;
  final String imageUrl;
  final String? releaseDate;
  final bool isMix;
  final List<String> suggestedQueries;

  SongMetadata({
    required this.artist,
    required this.title,
    required this.album,
    required this.genre,
    required this.imageUrl,
    required this.isMix,
    required this.suggestedQueries,
    this.releaseDate,
  });

    factory SongMetadata.fromJson(Map<String, dynamic> json) => SongMetadata(
        artist: json['artist'] ?? '',
        title: json['title'] ?? '',
        album: json['album'] ?? '',
        genre: json['genre'] ?? '',
        imageUrl: json['imageUrl'] ?? '',
        releaseDate: json['releaseDate'],
        isMix: json['isMix'] ?? false,
        suggestedQueries: List<String>.from(json['suggestedQueries'] ?? []),
      );

  Map<String, dynamic> toJson() => {
        'artist': artist,
        'title': title,
        'album': album,
        'genre': genre,
        'imageUrl': imageUrl,
        'releaseDate': releaseDate,
        'isMix': isMix,
        'suggestedQueries': suggestedQueries,
      };

  String? randomQuery() {
    if (suggestedQueries.isEmpty) return null;
    return suggestedQueries[Random().nextInt(suggestedQueries.length)];
  }
}

class GeminiService {
  static const _endpoint =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent';
  static const _cacheKey = 'gemini_song_metadata';

  final http.Client _client;
  GeminiService({http.Client? client}) : _client = client ?? http.Client();

  bool get _hasApiKey => ApiConfig.geminiApiKey.isNotEmpty;

  Future<Map<String, dynamic>> _loadCache() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null) return {};
    return Map<String, dynamic>.from(jsonDecode(raw));
  }

  Future<void> _saveToCache(String key, Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    final cache = await _loadCache();
    cache[key] = data;
    await prefs.setString(_cacheKey, jsonEncode(cache));
  }

  /// Returns metadata for a song title, using local cache when available.
  Future<SongMetadata?> getSongMetadata(String videoTitle) async {
    final key = videoTitle.toLowerCase();

    // 1. Check cache
    final cache = await _loadCache();
    if (cache.containsKey(key)) {
      return SongMetadata.fromJson(cache[key]);
    }

    // 2. No API key — use regex as last resort
    if (!_hasApiKey) {
      rlog('[Gemini] no API key, using regex for: "$videoTitle"');
      return _regexFallback(videoTitle);
    }

    // 3. Call Gemini
    rlog('[Gemini] calling API for: "$videoTitle"');
    try {
      final response = await _client.post(
        Uri.parse('$_endpoint?key=${ApiConfig.geminiApiKey}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {
                  'text': '''Analyze this YouTube music title. Return ONLY this JSON (no markdown):
{"artist":"<name>","genre":"<genre>","isMix":<bool>,"suggestedQueries":["<q1>","<q2>","<q3>","<q4>","<q5>"]}

Rules:
- isMix=true if compilation/mix/greatest hits/playlist in any language
- artist = detected artist name (empty string if unknown or mix)
- genre = primary music genre
- suggestedQueries = 5 search queries in format "<genre or subgenre> best songs" or "<genre> most popular", covering the same genre and related subgenres. Never include artist names or song titles.
  Example for vallenato: ["vallenato romantico best songs","vallenato clasico most popular","cumbia colombiana best songs","musica tropical best songs","vallenato moderno hits"]
  Example for reggaeton: ["reggaeton best songs","reggaeton romantico most popular","latin trap hits","perreo hits","urbano latino best songs"]
- Return ONLY valid JSON, no markdown.

Title: "$videoTitle"'''
                }
              ]
            }
          ],
          'generationConfig': {'maxOutputTokens': 1024, 'temperature': 0.2},
        }),
      );

      if (response.statusCode != 200) {
        rlog('[Gemini] API error ${response.statusCode}');
        return null;
      }

      final data = jsonDecode(response.body);
      final text = data['candidates']?[0]?['content']?['parts']?[0]?['text'] as String?;
      if (text == null) return null;

      final cleaned = text.replaceAll(RegExp(r'```json|```'), '').trim();
      try {
        final metadata = SongMetadata.fromJson(jsonDecode(cleaned));
        rlog('[Gemini] artist=${metadata.artist}, genre=${metadata.genre}, isMix=${metadata.isMix}');
        rlog('[Gemini] queries=${metadata.suggestedQueries}');
        await _saveToCache(key, metadata.toJson());
        return metadata;
      } catch (e) {
        rlog('[Gemini] JSON parse error: $e\nRaw: $cleaned');
        return null;
      }
    } catch (e) {
      rlog('[Gemini] exception: $e');
      return null;
    }
  }

  /// Only used when no API key is available
  SongMetadata? _regexFallback(String title) {
    final cleaned = title
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .replaceAll(RegExp(r'official|video|audio|lyrics|hd|4k|letra', caseSensitive: false), '')
        .trim();
    String? artist;
    if (cleaned.contains(' - ')) {
      final parts = cleaned.split(' - ');
      artist = parts.first.trim().split(' ').length <= parts.last.trim().split(' ').length
          ? parts.first.trim()
          : parts.last.trim();
    } else if (cleaned.contains(', ')) {
      artist = cleaned.split(', ').last.trim().replaceAll(RegExp(r'\s*-\s*$'), '').trim();
    }
    if (artist == null || artist.isEmpty) return null;
    return SongMetadata(
      artist: artist,
      title: artist.isEmpty ? title : '',
      album: '',
      genre: '',
      imageUrl: '',
      isMix: false,
      suggestedQueries: ['$artist most popular songs', '$artist best hits'],
    );
  }

  /// Extract artist and clean title from a raw YouTube video title.
  /// Uses Gemini API when available, falls back to regex.
  /// Results are cached by raw title.
  Future<SongInfo> extractSongInfo(String? rawTitle) async {
    final key = (rawTitle ?? '').toLowerCase();

    // 1. Check cache
    final cache = await _loadCache();
    if (cache.containsKey(key)) {
      final data = cache[key];
      return SongInfo(
        artist: data['artist'] ?? '',
        title: data['title'] ?? rawTitle,
      );
    }

    // 2. Try Gemini API
    if (_hasApiKey) {
      try {
        final response = await _client.post(
          Uri.parse('$_endpoint?key=${ApiConfig.geminiApiKey}'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'contents': [
              {
                'parts': [
                  {
                    'text': '''Analyze this YouTube music title. Return ONLY this JSON (no markdown):
{"artist":"<name>","title":"<clean title>"}

Rules:
- artist = detected artist name (empty string if unknown)
- title = clean song title WITHOUT the artist name, without parentheticals like "(Official Video)", "[Lyrics]", etc.
- Remove words like official, video, audio, lyrics, hd, 4k, letra
- If title contains " - ", the part before " - " is typically the artist

Title: "$rawTitle"'''
                  }
                ]
              }
            ],
            'generationConfig': {'maxOutputTokens': 512, 'temperature': 0.2},
          }),
        );

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final text = data['candidates']?[0]?['content']?['parts']?[0]?['text'] as String?;
          if (text != null) {
            final cleaned = text.replaceAll(RegExp(r'```json|```'), '').trim();
            try {
              final json = jsonDecode(cleaned);
              final artist = (json['artist'] ?? '').toString();
              final title = (json['title'] ?? rawTitle).toString();
              final result = SongInfo(artist: artist, title: title);
              await _saveToCache(key, {'artist': result.artist, 'title': result.title});
              rlog('[Gemini] song info: artist="$artist", title="$title"');
              return result;
            } catch (e) {
              rlog('[Gemini] song info JSON parse error: $e\nRaw: $cleaned');
            }
          }
        } else {
          rlog('[Gemini] song info API error ${response.statusCode}');
        }
      } catch (e) {
        rlog('[Gemini] song info exception: $e');
      }
    }

    // 3. Fallback to regex
    return _regexExtractSongInfo(rawTitle ?? '');
  }

  SongInfo _regexExtractSongInfo(String rawTitle) {
    final cleaned = rawTitle
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .replaceAll(RegExp(r'official|video|audio|lyrics|hd|4k|letra', caseSensitive: false), '')
        .trim();

    String? artist;
    String title = cleaned;

    if (cleaned.contains(' - ')) {
      final parts = cleaned.split(' - ');
      artist = parts.first.trim().split(' ').length <= parts.last.trim().split(' ').length
          ? parts.first.trim()
          : parts.last.trim();
      title = parts.where((p) => p.trim().toLowerCase() != artist!.toLowerCase()).join(' - ').trim();
    } else if (cleaned.contains(', ')) {
      artist = cleaned.split(', ').last.trim().replaceAll(RegExp(r'\s*-\s*$'), '').trim();
      title = cleaned.split(', ').first.trim();
    }

    return SongInfo(
      artist: artist ?? '',
      title: title.isEmpty ? rawTitle : title,
    );
  }
}

/// Result of song info extraction: artist name and clean title.
class SongInfo {
  final String artist;
  final String title;

  SongInfo({required this.artist, required this.title});
}
