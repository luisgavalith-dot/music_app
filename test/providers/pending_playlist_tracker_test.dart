import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/providers/pending_playlist_tracker.dart';

class _FakeStore implements PendingPlaylistStore {
  final List<String> ops = [];
  String? savedName;
  List<Song>? savedSongsList;
  int? savedLikedCount;
  int saveCount = 0;
  int clearCount = 0;
  int savePlaylistCount = 0;
  String? savedPlaylistName;
  List<Song>? savedPlaylistSongs;

  @override
  Future<void> save(String name, List<Song> songs, int likedCount) async {
    ops.add('save:$name:${songs.length}:$likedCount');
    savedName = name;
    // Keep a copy so later tracker mutations don't affect the recorded list.
    savedSongsList = List.of(songs);
    savedLikedCount = likedCount;
    saveCount++;
  }

  @override
  Future<void> clear() async {
    ops.add('clear');
    clearCount++;
  }

  @override
  Future<void> savePlaylist(String name, List<Song> songs) async {
    ops.add('savePlaylist:$name:${songs.length}');
    savedPlaylistName = name;
    savedPlaylistSongs = List.of(songs);
    savePlaylistCount++;
  }
}

Song _song(String id, {int minutes = 4}) => Song(
      id: id,
      title: 'Song $id',
      artist: 'Artist',
      album: 'Album',
      imageUrl: '',
      originalName: 'Song $id',
      audioUrl: '',
      duration: Duration(minutes: minutes),
    );

void main() {
  late _FakeStore store;
  late PendingPlaylistTracker tracker;
  final seed = _song('seed', minutes: 4);
  final s1 = _song('s1', minutes: 4);
  final s2 = _song('s2', minutes: 4);
  final s3 = _song('s3', minutes: 4);

  setUp(() {
    store = _FakeStore();
    tracker = PendingPlaylistTracker(store: store);
  });

  group('arm', () {
    test('activates tracker with seed song and persists', () {
      tracker.arm('queen', seed);

      expect(tracker.isActive, isTrue);
      expect(tracker.name, 'queen');
      expect(tracker.songs, hasLength(1));
      expect(tracker.songs!.first.id, 'seed');
      expect(tracker.likedCount, 0);
      expect(store.saveCount, 1);
      expect(store.savedName, 'queen');
    });

    test('re-arming resets liked count and song list', () {
      tracker.arm('queen', seed);
      tracker.trackSuggested(s1);
      tracker.arm('pop', s2);

      expect(tracker.name, 'pop');
      expect(tracker.songs!.map((s) => s.id), ['s2']);
      expect(tracker.likedCount, 0);
    });
  });

  group('clear', () {
    test('deactivates tracker and persists clear', () {
      tracker.arm('queen', seed);
      tracker.clear();

      expect(tracker.isActive, isFalse);
      expect(tracker.name, isNull);
      expect(tracker.songs, isNull);
      expect(store.clearCount, 1);
    });
  });

  group('restore', () {
    test('restores state after restart', () {
      tracker.restore('queen', [seed, s1, s2], 1);

      expect(tracker.isActive, isTrue);
      expect(tracker.name, 'queen');
      expect(tracker.songs!.map((s) => s.id), ['seed', 's1', 's2']);
      expect(tracker.likedCount, 1);
    });

    test('ignores empty song lists', () {
      tracker.restore('queen', [], 0);

      expect(tracker.isActive, isFalse);
    });

    test('does not persist on restore (already persisted)', () {
      tracker.restore('queen', [seed], 0);
      expect(store.saveCount, 0);
    });
  });

  group('trackPlayed', () {
    test('adds played song and persists', () {
      tracker.arm('queen', seed);
      tracker.trackPlayed(s1);

      expect(tracker.songs!.map((s) => s.id), ['seed', 's1']);
      expect(store.saveCount, 2);
      expect(store.savedSongsList!.map((s) => s.id), ['seed', 's1']);
    });

    test('deduplicates repeated plays of the same song', () {
      tracker.arm('queen', seed);
      tracker.trackPlayed(s1);
      tracker.trackPlayed(s1);
      tracker.trackPlayed(seed);

      expect(tracker.songs!.map((s) => s.id), ['seed', 's1']);
    });

    test('no-op when tracker is inactive', () {
      tracker.trackPlayed(s1);
      expect(tracker.isActive, isFalse);
      expect(store.saveCount, 0);
    });
  });

  group('trackSuggested', () {
    test('appends suggestion and persists', () {
      tracker.arm('queen', seed);
      tracker.trackSuggested(s1);

      expect(tracker.songs!.map((s) => s.id), ['seed', 's1']);
      expect(store.saveCount, 2);
      expect(store.savedSongsList!.map((s) => s.id), ['seed', 's1']);
    });

    test('no-op when tracker is inactive', () {
      tracker.trackSuggested(s1);
      expect(tracker.isActive, isFalse);
      expect(store.saveCount, 0);
    });
  });

  group('trackSuggestedAll', () {
    test('adds only new songs, capped at 5', () {
      tracker.arm('queen', seed);
      final batch = [seed, s1, s2, s3, _song('s4'), _song('s5'), _song('s6')];
      tracker.trackSuggestedAll(batch);

      // seed + 5 new (s6 dropped)
      expect(tracker.songs!.length, 6);
      expect(tracker.songs!.map((s) => s.id), ['seed', 's1', 's2', 's3', 's4', 's5']);
    });

    test('no-op when inactive', () {
      tracker.trackSuggestedAll([s1, s2]);
      expect(store.saveCount, 0);
    });
  });

  group('markLiked', () {
    test('seed song never counts toward liked count', () {
      tracker.arm('queen', seed);
      tracker.markLiked(seed, 600);

      expect(tracker.likedCount, 0);
      expect(store.savePlaylistCount, 0);
    });

    test('unknown song does not count', () {
      tracker.arm('queen', seed);
      tracker.markLiked(_song('other'), 600);

      expect(tracker.likedCount, 0);
    });

    test('suggested song past 50% counts as liked', () {
      tracker.arm('queen', seed);
      tracker.trackSuggested(s1);
      tracker.markLiked(s1, 150); // 150s of a 240s song = 62.5%

      expect(tracker.likedCount, 1);
    });

    test('suggested song under 50% does not count', () {
      tracker.arm('queen', seed);
      tracker.trackSuggested(s1);
      tracker.markLiked(s1, 100); // 100s of 240s = 41%

      expect(tracker.likedCount, 0);
    });

    test('long song (>=6min) uses 3-minute rule', () {
      tracker.arm('queen', seed);
      final longSong = _song('long', minutes: 8);
      tracker.trackSuggested(longSong);

      tracker.markLiked(longSong, 200); // 200s of 480s = 42% but >= 180s
      expect(tracker.likedCount, 1);

      tracker.markLiked(_song('long2', minutes: 8), 170); // < 180s
      expect(tracker.likedCount, 1);
    });

    test('inactive tracker ignores marks', () {
      tracker.markLiked(s1, 600);
      expect(tracker.likedCount, 0);
    });
  });

  group('finish', () {
    test('saves every tracked song to Recently Played and clears state', () async {
      tracker.arm('queen', seed);
      tracker.trackPlayed(s1);
      tracker.trackPlayed(s2);
      tracker.markLiked(s1, 200);

      final saved = tracker.finish();

      expect(saved, isNotNull);
      expect(saved!.name, 'queen');
      expect(saved.songs.map((s) => s.id), ['seed', 's1', 's2']);
      expect(store.savePlaylistCount, 1);
      expect(store.savedPlaylistName, 'queen');
      expect(store.savedPlaylistSongs!.map((s) => s.id), ['seed', 's1', 's2']);
      expect(tracker.isActive, isFalse);
      expect(store.clearCount, 1);
    });

    test('single-song session is not saved', () {
      tracker.arm('queen', seed);

      final saved = tracker.finish();

      expect(saved, isNull);
      expect(store.savePlaylistCount, 0);
      expect(store.clearCount, 1);
    });

    test('inactive tracker just clears', () {
      expect(tracker.finish(), isNull);
      expect(store.savePlaylistCount, 0);
      expect(store.clearCount, 1);
    });

    test('saved snapshot is independent of later mutations', () async {
      tracker.arm('queen', seed);
      tracker.trackPlayed(s1);
      final saved = tracker.finish();
      tracker.trackPlayed(s2); // after finish — must not affect the snapshot

      await Future<void>.delayed(Duration.zero);

      expect(saved!.songs.map((s) => s.id), ['seed', 's1']);
      expect(store.savedPlaylistSongs!.map((s) => s.id), ['seed', 's1']);
    });
  });
}
