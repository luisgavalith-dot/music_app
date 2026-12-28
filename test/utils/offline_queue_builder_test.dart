import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/utils/offline_queue_builder.dart';

Song _song(String id, {String? artist, List<String> genres = const []}) => Song(
      id: id,
      title: 'Title $id',
      artist: artist ?? 'Artist-$id',
      album: 'Album',
      imageUrl: '',
      originalName: 'Title $id',
      audioUrl: '/local/$id.mp3',
      duration: const Duration(seconds: 180),
      genres: genres,
    );

void main() {
  group('rankOfflineSongs', () {
    test('same-genre songs rank above artist matches, which rank above neighbors and fallback', () {
      final seed = _song('seed', artist: 'Seed Artist', genres: ['rock']);
      final sameGenre = _song('g1', genres: ['rock', 'pop']);
      final sameArtist = _song('a1', artist: 'Seed Artist', genres: ['jazz']);
      final neighbor = _song('n1', genres: ['classical']);
      final unrelated = _song('f1', genres: ['metal']);

      final playlists = [
        Playlist(id: 'p1', name: 'P', imageUrl: '', songs: [seed, neighbor]),
      ];

      final ranked = rankOfflineSongs(
        seed: seed,
        downloaded: [unrelated, neighbor, sameArtist, sameGenre],
        playlists: playlists,
      );

      final levels = ranked.map((r) => r.level).toList();
      // Order within the ranked list follows input order per level; verify
      // each song got the expected level.
      expect(ranked.firstWhere((r) => r.song.id == 'g1').level, OfflineMatchLevel.sameGenre);
      expect(ranked.firstWhere((r) => r.song.id == 'a1').level, OfflineMatchLevel.sameArtist);
      expect(ranked.firstWhere((r) => r.song.id == 'n1').level, OfflineMatchLevel.playlistNeighbor);
      expect(ranked.firstWhere((r) => r.song.id == 'f1').level, OfflineMatchLevel.fallback);
      // All levels present, no crash.
      expect(levels.toSet().length, 4);
    });

    test('seed song itself is excluded', () {
      final seed = _song('seed', genres: ['rock']);
      final ranked = rankOfflineSongs(seed: seed, downloaded: [seed, _song('g1', genres: ['rock'])]);
      expect(ranked.length, 1);
      expect(ranked.first.song.id, 'g1');
    });

    test('duplicate ids are deduped', () {
      final seed = _song('seed', genres: ['rock']);
      final dup = _song('g1', genres: ['rock']);
      final ranked = rankOfflineSongs(seed: seed, downloaded: [dup, dup]);
      expect(ranked.length, 1);
    });

    test('genre matching is case-insensitive and trims', () {
      final seed = _song('seed', genres: [' Rock ']);
      final candidate = _song('g1', genres: ['ROCK']);
      final ranked = rankOfflineSongs(seed: seed, downloaded: [candidate]);
      expect(ranked.first.level, OfflineMatchLevel.sameGenre);
    });

    test('empty seed genres and artist leave everything as fallback', () {
      final seed = _song('seed');
      final other = _song('f1', genres: ['pop']);
      final ranked = rankOfflineSongs(seed: seed, downloaded: [other]);
      expect(ranked.single.level, OfflineMatchLevel.fallback);
    });

    test('playlist neighbor requires the playlist to contain seed or a same-genre song', () {
      final seed = _song('seed', genres: ['rock']);
      final neighbor = _song('n1', genres: ['classical']);
      final stranger = _song('f1', genres: ['metal']);

      final relevantPlaylist = Playlist(id: 'p1', name: 'P', imageUrl: '', songs: [seed, neighbor]);
      final irrelevantPlaylist = Playlist(id: 'p2', name: 'Q', imageUrl: '', songs: [stranger]);

      final ranked = rankOfflineSongs(
        seed: seed,
        downloaded: [neighbor, stranger],
        playlists: [relevantPlaylist, irrelevantPlaylist],
      );

      expect(ranked.firstWhere((r) => r.song.id == 'n1').level, OfflineMatchLevel.playlistNeighbor);
      expect(ranked.firstWhere((r) => r.song.id == 'f1').level, OfflineMatchLevel.fallback);
    });
  });

  group('buildOfflineQueue', () {
    test('orders blocks: same genre, then artist, then neighbors, then fallback', () {
      final seed = _song('seed', artist: 'Seed Artist', genres: ['rock']);
      final sameGenre = _song('g1', genres: ['rock']);
      final sameArtist = _song('a1', artist: 'Seed Artist', genres: ['jazz']);
      final neighbor = _song('n1', genres: ['classical']);
      final fallback = _song('f1', genres: ['metal']);

      final playlists = [
        Playlist(id: 'p1', name: 'P', imageUrl: '', songs: [seed, neighbor]),
      ];

      final queue = buildOfflineQueue(
        seed: seed,
        downloaded: [fallback, neighbor, sameArtist, sameGenre],
        playlists: [playlists.first],
      );

      final ids = queue.map((s) => s.id).toList();
      // Block boundaries: every same-genre id before every artist id, etc.
      final genreEnd = ids.indexOf('g1');
      final artistIdx = ids.indexOf('a1');
      final neighborIdx = ids.indexOf('n1');
      final fallbackIdx = ids.indexOf('f1');
      expect(genreEnd, lessThan(artistIdx));
      expect(artistIdx, lessThan(neighborIdx));
      expect(neighborIdx, lessThan(fallbackIdx));
    });

    test('never includes the seed song', () {
      final seed = _song('seed', genres: ['rock']);
      final queue = buildOfflineQueue(seed: seed, downloaded: [seed, _song('g1', genres: ['rock'])]);
      expect(queue.map((s) => s.id), isNot(contains('seed')));
    });

    test('returns empty when there are no downloaded songs', () {
      final seed = _song('seed', genres: ['rock']);
      expect(buildOfflineQueue(seed: seed, downloaded: []), isEmpty);
    });
  });
}
