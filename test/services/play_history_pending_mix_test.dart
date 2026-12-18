import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/play_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pending mix persists with song metadata and can be cleared', () async {
    SharedPreferences.setMockInitialValues({});
    final history = PlayHistoryService();
    final songs = [
      Song(
        id: 'one',
        title: 'Song One',
        artist: 'Artist',
        album: 'Album',
        imageUrl: '',
        originalName: 'Original One',
        audioUrl: '',
        duration: const Duration(seconds: 180),
        genres: const ['pop'],
        releaseDate: DateTime(2020),
      ),
      Song(
        id: 'two',
        title: 'Song Two',
        artist: 'Artist',
        album: '',
        imageUrl: '',
        originalName: 'Original Two',
        audioUrl: '',
        duration: const Duration(seconds: 180),
      ),
    ];

    await history.savePendingMix(songs);
    final loaded = await history.loadPendingMix();
    expect(loaded.map((s) => s.id), ['one', 'two']);
    expect(loaded.first.originalName, 'Original One');
    expect(loaded.first.genres, ['pop']);
    expect(loaded.first.releaseDate, DateTime(2020));

    await history.savePendingMix([]);
    expect(await history.loadPendingMix(), isEmpty);
  });
}
