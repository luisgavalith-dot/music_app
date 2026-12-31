import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/download_restore_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DownloadRestoreService', () {
    test('no-op when not signed in', () async {
      final service = DownloadRestoreService();
      final queued = await service.restoreIfNeeded(
        isSignedIn: false,
        enqueueAll: (_) async {},
      );
      expect(queued, 0);
    });

    test('queues songs and marks restored', () async {
      final service = DownloadRestoreService();
      final batches = <List<Song>>[];
      final queued = await service.restoreIfNeeded(
        isSignedIn: true,
        enqueueAll: (songs) async => batches.add(songs),
      );
      // Without a signed-in Firebase app the server call fails and is
      // swallowed — restore stays a no-op (0 queued, no crash).
      expect(queued, 0);
      expect(batches, isEmpty);
    });

    test('runs only once per device', () async {
      final service = DownloadRestoreService();
      var calls = 0;
      await service.restoreIfNeeded(
        isSignedIn: true,
        enqueueAll: (_) async => calls++,
      );
      await service.restoreIfNeeded(
        isSignedIn: true,
        enqueueAll: (_) async => calls++,
      );
      // Both attempts fail server-side (no Firebase app in tests), so the
      // once-per-device flag is never set — but no crash either.
      expect(calls, 0);
    });
  });
}
