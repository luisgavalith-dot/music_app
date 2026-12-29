import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/providers/download_manager.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/providers/pending_playlist_tracker.dart';
import 'package:music_app/screens/library_screen.dart';
import 'package:music_app/services/play_history_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_player.dart';

/// End-to-end test of the playlist-save flow with REAL persistence:
///
/// playback session (arm → trackPlayed → finish)
///   → PlayHistoryService.savePlaylist (Recently Played)
///   → LibraryScreen Playlists tab shows the saved playlist
///   → deleting the playlist cleans up orphan songs (library + history)
///
/// Uses SharedPreferences mock so no platform channels are needed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Song song(String id) => Song(
        id: id,
        title: 'Song $id',
        artist: 'Artist $id',
        album: 'Album',
        imageUrl: '',
        originalName: 'Song $id',
        audioUrl: '',
        duration: const Duration(seconds: 200),
        genres: const ['pop'],
      );

  Widget wrap(Widget child, [FakePlayer? player]) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicPlayerProvider>.value(
            value: player ?? FakePlayer()),
        ChangeNotifierProvider<AuthProvider>.value(value: FakeAuthProvider()),
        ChangeNotifierProvider<DownloadManager>.value(value: DownloadManager()),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('session playlist is saved to Recently Played and shown in Library', (tester) async {
    final history = PlayHistoryService();
    final player = FakePlayer();
    final tracker = PendingPlaylistTracker(store: _TestStore(history));

    // 1. Playback starts: session armed with the seed song.
    tracker.arm('Session Seed', song('seed'));

    // 2. Songs play in the queue; each completed play is tracked.
    tracker.trackPlayed(song('next1'));
    tracker.trackPlayed(song('next2'));
    // Allow the unawaited persistence futures to run.
    await tester.pump(const Duration(milliseconds: 100));

    // 3. A liked (fully-played) suggested song bumps the liked count.
    tracker.markLiked(song('next1'), 150);

    // 4. Session ends (user starts different playback / app closes):
    //    the whole played queue is saved to Recently Played.
    final saved = tracker.finish();
    expect(saved, isNotNull);
    expect(saved!.name, 'Session Seed');
    expect(saved.songs.map((s) => s.id), ['seed', 'next1', 'next2']);
    // Flush the unawaited savePlaylist persistence.
    await tester.pump(const Duration(milliseconds: 300));

    // 5. The saved playlist is persisted and loadable.
    final playlists = await history.loadPlaylists();
    expect(playlists, hasLength(1));
    expect(playlists.first.name, 'Session Seed');
    expect(playlists.first.songs.map((s) => s.id), ['seed', 'next1', 'next2']);

    // 6. The Library Playlists tab shows it. The screen reads playlists
    // from the provider, so the fake serves the persisted data.
    player.playlists = playlists;
    await tester.pumpWidget(wrap(const LibraryScreen(), player));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    // Open the Playlists tab. Fixed pumps instead of pumpAndSettle — the
    // song tiles' equalizer animation repeats forever.
    await tester.tap(find.text('  Playlists  '));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Session Seed'), findsOneWidget);
  });

  testWidgets('deleting the playlist removes orphan songs from the library', (tester) async {
    final history = PlayHistoryService();
    // Two playlists share 'shared'; 'orphan' is only in p1.
    await history.savePlaylist('First', [song('orphan'), song('shared')]);
    await history.savePlaylist('Second', [song('shared')]);
    // Seed library metadata + history for both songs.
    await history.recordPlay(song('orphan'), 150);
    await history.recordPlay(song('shared'), 150);

    // Sanity: both songs are in the library metadata.
    final knownBefore = await history.getRecentSongs(limit: 10);
    expect(knownBefore.map((s) => s.id), containsAll(['orphan', 'shared']));

    // Delete 'First' → 'orphan' is orphaned, 'shared' stays (in 'Second').
    final playlistsBefore = await history.loadPlaylists();
    final firstId = playlistsBefore.firstWhere((p) => p.name == 'First').id;
    final orphans = await history.deletePlaylist(firstId);
    expect(orphans.map((s) => s.id), ['orphan']);

    // Orphan is gone from library metadata and history.
    final recent = await history.getRecentSongs(limit: 10);
    expect(recent.map((s) => s.id), isNot(contains('orphan')));
    expect(recent.map((s) => s.id), contains('shared'));

    // Only the second playlist remains.
    final playlists = await history.loadPlaylists();
    expect(playlists, hasLength(1));
    expect(playlists.first.name, 'Second');
  });
}

/// Test store that mirrors the production adapter in
/// music_player_provider.dart (_PendingPlaylistStoreAdapter).
class _TestStore implements PendingPlaylistStore {
  _TestStore(this._history);

  final PlayHistoryService _history;

  @override
  Future<void> save(String name, List<Song> songs, int likedCount) =>
      _history.savePendingPlaylist(name, songs, likedCount);

  @override
  Future<void> clear() => _history.clearPendingPlaylist();

  @override
  Future<void> savePlaylist(String name, List<Song> songs) =>
      _history.savePlaylist(name, songs);
}
