import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/play_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pending playlist persists with songs and liked count, then clears', () async {
    SharedPreferences.setMockInitialValues({});
    final history = PlayHistoryService();
    final songs = [
      Song(
        id: 'seed',
        title: 'Seed Song',
        artist: 'Artist',
        album: 'Album',
        imageUrl: '',
        originalName: 'Seed Original',
        audioUrl: '',
        duration: const Duration(seconds: 200),
        genres: const ['rock'],
        releaseDate: DateTime(2021),
      ),
      Song(
        id: 'suggested',
        title: 'Suggested Song',
        artist: 'Artist',
        album: '',
        imageUrl: '',
        originalName: 'Suggested Original',
        audioUrl: '',
        duration: const Duration(seconds: 240),
      ),
    ];

    await history.savePendingPlaylist('hades', songs, 1);
    final loaded = await history.loadPendingPlaylist();
    expect(loaded, isNotNull);
    expect(loaded!.name, 'hades');
    expect(loaded.likedCount, 1);
    expect(loaded.songs.map((s) => s.id), ['seed', 'suggested']);
    expect(loaded.songs.first.originalName, 'Seed Original');
    expect(loaded.songs.first.genres, ['rock']);
    expect(loaded.songs.first.releaseDate, DateTime(2021));

    await history.clearPendingPlaylist();
    expect(await history.loadPendingPlaylist(), isNull);
  });

  test('loadPendingPlaylist returns null for missing or corrupt data', () async {
    SharedPreferences.setMockInitialValues({});
    final history = PlayHistoryService();

    expect(await history.loadPendingPlaylist(), isNull);

    SharedPreferences.setMockInitialValues({
      'flutter.saved_pending_playlist': 'not json',
    });
    expect(await history.loadPendingPlaylist(), isNull);
  });
}
