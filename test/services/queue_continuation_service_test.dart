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
  String? lastSeedTitle;
  String? lastSeedArtist;
  List<String>? lastSeedGenres;
  int? lastSeedReleaseYear;

  _FakeServer(this.result);

  @override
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
    calls++;
    lastExcludeIds = excludeIds;
    lastSeedTitle = seedTitle;
    lastSeedArtist = seedArtist;
    lastSeedGenres = seedGenres;
    lastSeedReleaseYear = seedReleaseYear;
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
  int? year,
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
      releaseDate: year == null ? null : DateTime(year),
    );

void main() {
  group('QueueContinuationService.buildMix', () {
    test('filters unrelated, blocked, long, and duplicate candidates and ranks by similarity', () {
      final seed = _song(
        'seed',
        title: 'Seed Song',
        artist: 'Seed Artist',
        genres: ['pop'],
        year: 2020,
      );
      final candidates = [
        seed,
        _song('wrong', title: 'Metal Track', artist: 'Other', genres: ['metal']),
        _song('same-artist', title: 'Another Track', artist: 'Seed Artist'),
        _song('same-genre', title: 'Different', artist: 'Other', genres: ['pop']),
        _song('blocked-live', title: 'Seed Song Live', artist: 'Seed Artist'),
        _song('long', title: 'Long Pop', artist: 'Other', genres: ['pop'], seconds: 700),
        _song('short', title: 'Short Pop', artist: 'Other', genres: ['pop'], seconds: 30),
        _song('close-year', title: 'Another Title', artist: 'Other', genres: ['pop'], year: 2021),
        _song('duplicate-title', title: 'Different', artist: 'Other 2', genres: ['pop']),
      ];

      final result = QueueContinuationService.buildMix(
        candidates,
        seed: seed,
        currentQueue: [seed],
        limit: 3,
      );

      expect(result.map((s) => s.id), ['same-artist', 'close-year', 'same-genre']);
    });

    test('caps each artist at two songs', () {
      final seed = _song('seed', artist: 'Seed', genres: ['rock']);
      final result = QueueContinuationService.buildMix(
        [
          _song('a1', title: 'One', artist: 'Rock Band', genres: ['rock']),
          _song('a2', title: 'Two', artist: 'Rock Band', genres: ['rock']),
          _song('a3', title: 'Three', artist: 'Rock Band', genres: ['rock']),
          _song('b1', title: 'Other', artist: 'Other Band', genres: ['rock']),
        ],
        seed: seed,
        currentQueue: [seed],
      );

      expect(result.where((s) => s.artist == 'Rock Band').length, 2);
      expect(result.map((s) => s.id), contains('b1'));
    });
  });

  group('QueueContinuationService.fetchNext', () {
    test('online uses only the server and passes seed metadata', () async {
      final seed = _song('seed', title: 'Seed', artist: 'A', genres: ['pop'], year: 2020);
      final queue = [seed];
      final server = _FakeServer(NextSongsResult(
        source: 'related',
        songs: [
          _song('n1', title: 'Next 1', artist: 'A'),
          _song('unrelated', title: 'No', artist: 'Z', genres: ['metal']),
        ],
      ));
      final downloads = _FakeDownloads([
        _song('downloaded', title: 'Downloaded', artist: 'A'),
      ]);
      final service = QueueContinuationService(
        server: server,
        downloads: downloads,
      );

      final result = await service.fetchNext(
        seed: seed,
        currentQueue: queue,
        isOnline: true,
      );

      expect(result.source, 'server:related');
      expect(result.songs.map((s) => s.id), ['n1']);
      expect(server.lastExcludeIds, ['seed']);
      expect(server.lastSeedTitle, 'Seed');
      expect(server.lastSeedArtist, 'A');
      expect(server.lastSeedGenres, ['pop']);
      expect(server.lastSeedReleaseYear, 2020);
      expect(downloads.calls, 0);
    });

    test('online failure returns empty and never falls back to downloads', () async {
      final seed = _song('seed', artist: 'A', genres: ['pop']);
      final server = _FakeServer(const NextSongsResult())..error = Exception('down');
      final downloads = _FakeDownloads([
        _song('downloaded', title: 'Downloaded', artist: 'A'),
      ]);
      final service = QueueContinuationService(server: server, downloads: downloads);

      final result = await service.fetchNext(
        seed: seed,
        currentQueue: [seed],
        isOnline: true,
      );

      expect(result.songs, isEmpty);
      expect(result.source, 'online-error');
      expect(downloads.calls, 0);
    });

    test('offline never calls the server and only uses seed artist/genre', () async {
      final oldMetal = _song('old-metal', artist: 'Old', genres: ['metal']);
      final seed = _song('seed', artist: 'A', genres: ['pop']);
      final server = _FakeServer(const NextSongsResult());
      final downloads = _FakeDownloads([
        _song('download-artist', title: 'Artist match', artist: 'A'),
        _song('download-genre', title: 'Genre match', artist: 'Other', genres: ['Pop']),
        _song('wrong', title: 'Wrong', artist: 'Other', genres: ['metal']),
        _song('seed', title: 'Seed', artist: 'A'),
      ]);
      final service = QueueContinuationService(server: server, downloads: downloads);

      final result = await service.fetchNext(
        seed: seed,
        currentQueue: [oldMetal, seed],
        isOnline: false,
      );

      expect(result.source, 'offline');
      expect(result.songs.map((s) => s.id).toSet(), {'download-artist', 'download-genre'});
      expect(result.songs.any((s) => s.id == 'wrong'), isFalse);
      expect(server.calls, 0);
    });

    test('returns none when both sources are unavailable/empty', () async {
      final seed = _song('seed', artist: 'A');
      final service = QueueContinuationService(
        server: _FakeServer(const NextSongsResult()),
        downloads: _FakeDownloads([]),
      );

      final result = await service.fetchNext(
        seed: seed,
        currentQueue: [seed],
        isOnline: false,
      );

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
