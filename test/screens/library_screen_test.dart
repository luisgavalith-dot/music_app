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
}
