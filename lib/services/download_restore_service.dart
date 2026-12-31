import 'package:shared_preferences/shared_preferences.dart';

import '../models/music_models.dart';
import '../utils/logger.dart';
import 'music_server_service.dart';

/// Restores the user's server-side download list onto this device.
///
/// On a new device (or after reinstall), the server's `downloadedSongs` list
/// is fetched and each song is re-enqueued for download. Best-effort: any
/// failure is logged and swallowed so startup is never blocked.
class DownloadRestoreService {
  DownloadRestoreService({MusicServerService? server, this.enabled = true})
      : _server = server ?? MusicServerService();

  final MusicServerService _server;

  /// Injectable for tests.
  final bool enabled;

  static const _restoredKey = 'downloads_restored_for_user';

  /// Runs once per signed-in user per device. Returns the number of songs
  /// queued for restore (0 when nothing to do).
  Future<int> restoreIfNeeded({
    required bool isSignedIn,
    required Future<void> Function(List<Song> songs) enqueueAll,
  }) async {
    if (!enabled || !isSignedIn) return 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      // Re-run per user is not tracked (no uid yet in debug bypass); a single
      // device-level flag keeps this from re-downloading on every launch.
      if (prefs.getBool(_restoredKey) == true) return 0;

      final songs = await _server.restoreDownloads();
      if (songs.isEmpty) {
        // Nothing on the server — mark done so we don't retry every launch.
        await prefs.setBool(_restoredKey, true);
        return 0;
      }

      // Only queue songs not already downloaded locally.
      await enqueueAll(songs);
      await prefs.setBool(_restoredKey, true);
      rlog('[DownloadRestore] queued ${songs.length} songs from server');
      return songs.length;
    } catch (e) {
      rlog('[DownloadRestore] restore failed: $e');
      return 0;
    }
  }

  /// Test/development helper: forces the next [restoreIfNeeded] to run again.
  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_restoredKey);
  }
}
