import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/download_service.dart';
import 'package:music_app/services/music_server_service.dart';
import 'package:music_app/services/queue_continuation_service.dart';

class _FakeServer extends MusicServerService {
  NextSongsResult result;
  Object? error;
  int calls = 0;
  List<String> lastExcludeIds = const [];

  _FakeServer(this.result);

  @override
  Future<NextSongsResult> getNextSongs(
    String videoId, {
    List<String> excludeIds = const [],
    int limit = 10,
    int minDurationSeconds = 60,
    int maxDurationSeconds = 900,
    int maxPerArtist = 2,
  }) async {
    calls++;
    lastExcludeIds = excludeIds;
    if (error != null) throw error!;
    return result;
  }
}

class _FakeDownloads extends DownloadService {
  final List<Song> songs;
  int calls = 0;

  _FakeDownloads(this.songs);

  @override
  Future<List<Song>> getDownloadedSongs() async {
    calls++;
    return songs;
  }
}

Song _song(
  String id, {
  String title = 'Title',
  String artist = 'Artist',
  List<String> genres = const [],
  int seconds = 200,
}) =>
    Song(
      id: id,
      title: title,
      artist: artist,
      album: '',
      imageUrl: '',
      originalName: title,
      audioUrl: '',
      duration: Duration(seconds: seconds),
      genres: genres,
    );

void main() {
  group('QueueContinuationService.filterCandidates', () {
    test('removes excluded, duplicates, bad durations, and extra artists', () {
      final queue = [_song('seed', title: 'Seed', artist: 'Seed Artist')];
      final candidates = [
        _song('seed', title: 'Seed'),
        _song('a1', title: 'One', artist: 'A'),
        _song('a2', title: 'One', artist: 'A'),
        _song('short', title: 'Short', artist: 'C', seconds: 30),
        _song('long', title: 'Long', artist: 'D', seconds: 1000),
        _song('b1', title: 'B1', artist: 'B'),
        _song('b2', title: 'B2', artist: 'B'),
        _song('b3', title: 'B3', artist: 'B'),
        _song('c1', title: 'C1', artist: 'C'),
        _song('e1', title: 'E1', artist: 'E'),
      ];

      final result = QueueContinuationService.filterCandidates(
        candidates,
        currentQueue: queue,
        limit: 4,
      );

      expect(result.map((s) => s.id), ['a1', 'b1', 'b2', 'c1']);
    });
  });

  group('QueueContinuationService.fetchNext', () {
    test('uses the server batch and passes the current queue as exclusions',
        () async {
      final queue = [_song('seed', title: 'Seed')];
      final server = _FakeServer(NextSongsResult(
        source: 'related',
        songs: [_song('n1', title: 'Next 1', artist: 'X')],
      ));
      final downloads = _FakeDownloads([]);
      final service = QueueContinuationService(
        server: server,
        downloads: downloads,
        random: Random(1),
      );

      final result =
          await service.fetchNext(seed: queue.first, currentQueue: queue);

      expect(result.source, 'server:related');
      expect(result.songs.map((s) => s.id), ['n1']);
      expect(server.lastExcludeIds, ['seed']);
      expect(downloads.calls, 0);
    });

    test('falls back to downloaded artist/genre matches on server failure',
        () async {
      final queue = [
        _song('seed', title: 'Seed', artist: 'A', genres: ['pop']),
      ];
      final server = _FakeServer(const NextSongsResult())
        ..error = Exception('down');
      final downloads = _FakeDownloads([
        _song('download1', title: 'Match1', artist: 'A'),
        _song('download2', title: 'Match2', artist: 'Other', genres: ['Pop']),
        _song('unrelated', title: 'No', artist: 'Z', genres: ['metal']),
        _song('seed', title: 'Seed', artist: 'A'),
      ]);
      final service = QueueContinuationService(
        server: server,
        downloads: downloads,
        random: Random(1),
      );

      final result =
          await service.fetchNext(seed: queue.first, currentQueue: queue);

      expect(result.source, 'offline');
      expect(result.songs.map((s) => s.id).toSet(), {'download1', 'download2'});
      expect(downloads.calls, 1);
    });

    test('returns source none when server and offline sources are empty',
        () async {
      final queue = [_song('seed', title: 'Seed', artist: 'A')];
      final service = QueueContinuationService(
        server: _FakeServer(const NextSongsResult()),
        downloads: _FakeDownloads([]),
      );

      final result =
          await service.fetchNext(seed: queue.first, currentQueue: queue);

      expect(result.source, 'none');
      expect(result.songs, isEmpty);
    });
  });

  group('QueueContinuationService.shouldSchedule', () {
    test('only schedules for the last track when auto-queue is on', () {
      expect(
        QueueContinuationService.shouldSchedule(
          autoAddSuggestions: true,
          isRepeating: false,
          isFastMode: false,
          hasCurrentSong: true,
          currentIndex: 2,
          queueLength: 3,
        ),
        isTrue,
      );
      expect(
        QueueContinuationService.shouldSchedule(
          autoAddSuggestions: false,
          isRepeating: false,
          isFastMode: false,
          hasCurrentSong: true,
          currentIndex: 2,
          queueLength: 3,
        ),
        isFalse,
      );
      expect(
        QueueContinuationService.shouldSchedule(
          autoAddSuggestions: true,
          isRepeating: true,
          isFastMode: false,
          hasCurrentSong: true,
          currentIndex: 2,
          queueLength: 3,
        ),
        isFalse,
      );
      expect(
        QueueContinuationService.shouldSchedule(
          autoAddSuggestions: true,
          isRepeating: false,
          isFastMode: false,
          hasCurrentSong: true,
          currentIndex: 1,
          queueLength: 3,
        ),
        isFalse,
      );
    });
  });

  group('QueueContinuationService.canApply', () {
    final snapshot = [_song('seed')];
    bool canApply({
      int token = 2,
      int currentToken = 2,
      bool autoAdd = true,
      bool repeating = false,
      bool fastMode = false,
      List<Song>? currentQueue,
      String seedId = 'seed',
    }) =>
        QueueContinuationService.canApply(
          token: token,
          currentToken: currentToken,
          autoAddSuggestions: autoAdd,
          isRepeating: repeating,
          isFastMode: fastMode,
          snapshot: snapshot,
          currentQueue: currentQueue ?? snapshot,
          seedId: seedId,
        );

    test('accepts the original seed and queue state', () {
      expect(canApply(), isTrue);
    });

    test('rejects stale tokens, repeat/fast mode, and changed queues', () {
      expect(canApply(currentToken: 3), isFalse);
      expect(canApply(repeating: true), isFalse);
      expect(canApply(fastMode: true), isFalse);
      expect(canApply(autoAdd: false), isFalse);
      expect(canApply(currentQueue: [...snapshot, _song('new')]), isFalse);
      expect(canApply(currentQueue: [_song('other')], seedId: 'seed'), isFalse);
    });
  });
}
