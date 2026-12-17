import 'dart:math';

import '../models/music_models.dart';
import '../utils/logger.dart';
import 'download_service.dart';
import 'music_server_service.dart';

class QueueContinuationResult {
  final List<Song> songs;
  final String source;

  const QueueContinuationResult({
    this.songs = const [],
    this.source = 'none',
  });
}

/// Resolves the next batch for a queue that reached its last track.
///
/// The music_app_server is the primary source. If the server fails or has no
/// candidates, downloaded songs matching the queue's artists/genres are used.
class QueueContinuationService {
  static const int defaultLimit = 10;
  static const int minDurationSeconds = 60;
  static const int maxDurationSeconds = 900;
  static const int maxPerArtist = 2;

  final MusicServerService _server;
  final DownloadService _downloads;
  final Random _random;

  QueueContinuationService({
    MusicServerService? server,
    DownloadService? downloads,
    Random? random,
  })  : _server = server ?? MusicServerService(),
        _downloads = downloads ?? DownloadService(),
        _random = random ?? Random();

  static bool shouldSchedule({
    required bool autoAddSuggestions,
    required bool isRepeating,
    required bool isFastMode,
    required bool hasCurrentSong,
    required int currentIndex,
    required int queueLength,
  }) =>
      autoAddSuggestions &&
      !isRepeating &&
      !isFastMode &&
      hasCurrentSong &&
      queueLength > 0 &&
      currentIndex == queueLength - 1;

  static bool canApply({
    required int token,
    required int currentToken,
    required bool autoAddSuggestions,
    required bool isRepeating,
    required bool isFastMode,
    required List<Song> snapshot,
    required List<Song> currentQueue,
    required String seedId,
  }) =>
      token == currentToken &&
      autoAddSuggestions &&
      !isRepeating &&
      !isFastMode &&
      currentQueue.isNotEmpty &&
      currentQueue.length == snapshot.length &&
      currentQueue.last.id == seedId;

  Future<QueueContinuationResult> fetchNext({
    required Song seed,
    required List<Song> currentQueue,
    int limit = defaultLimit,
  }) async {
    try {
      final result = await _server.getNextSongs(
        seed.id,
        excludeIds: currentQueue.map((s) => s.id).toList(),
        limit: limit,
        minDurationSeconds: minDurationSeconds,
        maxDurationSeconds: maxDurationSeconds,
        maxPerArtist: maxPerArtist,
      );
      final fresh = filterCandidates(
        result.songs,
        currentQueue: currentQueue,
        limit: limit,
      );
      if (fresh.isNotEmpty) {
        return QueueContinuationResult(
          songs: fresh,
          source: 'server:${result.source}',
        );
      }
    } catch (e) {
      rlog('[QueueContinuation] server next-songs failed: $e');
    }

    final offline = await _offlineNextSongs(
      currentQueue: currentQueue,
      limit: limit,
    );
    return QueueContinuationResult(
      songs: offline,
      source: offline.isEmpty ? 'none' : 'offline',
    );
  }

  Future<List<Song>> _offlineNextSongs({
    required List<Song> currentQueue,
    required int limit,
  }) async {
    final downloaded = await _downloads.getDownloadedSongs();
    if (downloaded.isEmpty) return [];

    final artists = currentQueue
        .map((s) => s.artist.trim().toLowerCase())
        .where((a) => a.isNotEmpty)
        .toSet();
    final genres = currentQueue
        .expand((s) => s.genres)
        .map((g) => g.trim().toLowerCase())
        .where((g) => g.isNotEmpty)
        .toSet();

    final matches = downloaded.where((song) {
      final artistMatch = artists.contains(song.artist.trim().toLowerCase());
      final genreMatch = song.genres.any(
        (g) => genres.contains(g.trim().toLowerCase()),
      );
      return artistMatch || genreMatch;
    }).toList();
    matches.shuffle(_random);
    return filterCandidates(
      matches,
      currentQueue: currentQueue,
      limit: limit,
    );
  }

  /// Applies client-side safeguards even when the server already filtered.
  static List<Song> filterCandidates(
    List<Song> candidates, {
    required List<Song> currentQueue,
    int limit = defaultLimit,
  }) {
    final excludeIds = currentQueue.map((s) => s.id).toSet();
    final seenIds = <String>{};
    final seenKeys = <String>{};
    final artistCounts = <String, int>{};
    final result = <Song>[];

    for (final song in candidates) {
      if (result.length >= limit) break;
      if (song.id.isEmpty ||
          excludeIds.contains(song.id) ||
          seenIds.contains(song.id)) {
        continue;
      }

      final title = song.title.trim().toLowerCase();
      final artist = song.artist.trim().toLowerCase();
      final key = title.isNotEmpty && artist.isNotEmpty
          ? '$title::$artist'
          : 'orig::${(song.originalName.isNotEmpty ? song.originalName : song.id).toLowerCase()}';
      if (seenKeys.contains(key)) continue;

      final seconds = song.duration.inSeconds;
      if (seconds > 0 &&
          (seconds < minDurationSeconds || seconds > maxDurationSeconds)) {
        continue;
      }

      final count = artistCounts[artist] ?? 0;
      if (artist.isNotEmpty && count >= maxPerArtist) continue;

      seenIds.add(song.id);
      seenKeys.add(key);
      if (artist.isNotEmpty) artistCounts[artist] = count + 1;
      result.add(song);
    }
    return result;
  }
}
