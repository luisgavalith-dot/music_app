import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/providers/download_manager.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/screens/library_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_player.dart';

/// Records delete() calls without touching the filesystem (the real
/// DownloadManager.delete is covered by download_manager_test.dart).
class _RecordingDownloadManager extends DownloadManager {
  final List<String> deletedIds = [];
  @override
  Future<void> delete(Song song) async => deletedIds.add(song.id);
}

Widget _wrap(Widget child, FakePlayer player, {DownloadManager? downloads}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicPlayerProvider>.value(value: player),
      ChangeNotifierProvider<AuthProvider>.value(value: FakeAuthProvider()),
      ChangeNotifierProvider<DownloadManager>.value(
        value: downloads ?? DownloadManager(),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    ),
  );
}

Future<void> _pumpLibrary(WidgetTester tester, FakePlayer player,
    {DownloadManager? downloads}) async {
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
      _wrap(const LibraryScreen(), player, downloads: downloads));
  // Flush the async loads (liked songs, downloads, playlists).
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('renders the four library tabs', (tester) async {
    final player = FakePlayer();
    await _pumpLibrary(tester, player);

    expect(find.byType(TabBar), findsOneWidget);
  });

  testWidgets('liked tab shows liked songs from history', (tester) async {
    final player = FakePlayer()
      ..mostLikedSongs = [fakeSong('l1', title: 'Liked Song')];
    await _pumpLibrary(tester, player);

    expect(find.text('Liked Song'), findsOneWidget);
  });

  testWidgets('playlists tab shows playlists from the player', (tester) async {
    final player = FakePlayer()
      ..playlists = [
        Playlist(
          id: 'p1',
          name: 'Road Trip',
          imageUrl: 'https://example.com/p.jpg',
          songs: const [],
        ),
      ];
    await _pumpLibrary(tester, player);

    // Playlists live on the second tab.
    await tester.tap(find.text('  Playlists  '));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Road Trip'), findsOneWidget);
  });

  testWidgets('empty library shows empty states', (tester) async {
    final player = FakePlayer();
    await _pumpLibrary(tester, player);

    // No song tiles anywhere.
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('tapping a liked song plays it', (tester) async {
    final player = FakePlayer()
      ..mostLikedSongs = [fakeSong('l1', title: 'Liked Song')];
    await _pumpLibrary(tester, player);

    await tester.tap(find.text('Liked Song'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(player.playSongCalls, 1);
    expect(player.lastPlayedSong?.id, 'l1');
  });

  testWidgets('tab switching does not crash', (tester) async {
    final player = FakePlayer()
      ..mostLikedSongs = [fakeSong('l1', title: 'Liked Song')];
    await _pumpLibrary(tester, player);

    // Switch through the tabs.
    await tester.tap(find.text('  Playlists  '));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('  Artists  '));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('  Genres  '));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('  Songs  '));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(LibraryScreen), findsOneWidget);
  });

  group('selection mode (songs tab)', () {
    Future<void> pumpWithSongs(WidgetTester tester, FakePlayer player,
        {DownloadManager? downloads}) async {
      player.mostLikedSongs = [
        fakeSong('a', title: 'Song A'),
        fakeSong('b', title: 'Song B'),
      ];
      await _pumpLibrary(tester, player, downloads: downloads);
      // Go to the Songs tab.
      await tester.tap(find.text('  Songs  '));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('long-press enters selection mode and shows the bar', (tester) async {
      final player = FakePlayer();
      await pumpWithSongs(tester, player);

      expect(find.text('1 selected'), findsNothing);
      await tester.longPress(find.text('Song A'));
      await tester.pump();

      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('Favorite'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    testWidgets('tapping selected songs toggles them; last deselect exits', (tester) async {
      final player = FakePlayer();
      await pumpWithSongs(tester, player);

      await tester.longPress(find.text('Song A'));
      await tester.pump();
      // Add Song B: 2 selected.
      await tester.tap(find.text('Song B'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);
      // Deselect Song B: back to 1.
      await tester.tap(find.text('Song B'));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);
      // Deselect Song A: selection mode exits entirely.
      await tester.tap(find.text('Song A'));
      await tester.pump();
      expect(find.text('1 selected'), findsNothing);
    });

    testWidgets('close button exits selection mode', (tester) async {
      final player = FakePlayer();
      await pumpWithSongs(tester, player);

      await tester.longPress(find.text('Song A'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();

      expect(find.text('1 selected'), findsNothing);
      expect(player.removedFromLibraryCalls, 0);
    });

    testWidgets('favorite only likes the selected songs', (tester) async {
      final player = FakePlayer();
      await pumpWithSongs(tester, player);

      await tester.longPress(find.text('Song A'));
      await tester.pump();
      await tester.tap(find.text('Favorite'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(player.toggleLikeCalls, 1);
      expect(player.removedFromLibraryCalls, 0);
      // Selection mode exits after the action.
      expect(find.text('1 selected'), findsNothing);
    });

    testWidgets('favorite skips songs that are already liked', (tester) async {
      final player = FakePlayer()..likedIds.add('a');
      await pumpWithSongs(tester, player);

      await tester.longPress(find.text('Song A'));
      await tester.pump();
      await tester.tap(find.text('Favorite'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(player.toggleLikeCalls, 0);
    });

    testWidgets('delete removes the selected song from the library', (tester) async {
      final player = FakePlayer();
      final downloads = _RecordingDownloadManager();
      addTearDown(downloads.dispose);

      await pumpWithSongs(tester, player, downloads: downloads);

      await tester.longPress(find.text('Song A'));
      await tester.pump();
      await tester.tap(find.text('Delete'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(player.removedFromLibraryIds, ['a']);
      expect(downloads.deletedIds, ['a']);
      // Selection mode exits after the delete.
      expect(find.text('1 selected'), findsNothing);
    });
  });
}
