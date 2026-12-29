import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/models/vibe.dart';
import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/providers/download_manager.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/widgets/recent_songs_grid.dart';
import 'package:music_app/widgets/song_card.dart';
import 'package:music_app/widgets/song_card_list.dart';
import 'package:music_app/widgets/fast_mode_section.dart';

import '../helpers/fake_player.dart';

export '../helpers/fake_player.dart' show FakeAuthProvider;

Widget _wrap(Widget child, FakePlayer player, {bool withDownloads = false}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicPlayerProvider>.value(value: player),
      ChangeNotifierProvider<AuthProvider>.value(value: FakeAuthProvider()),
      if (withDownloads)
        ChangeNotifierProvider<DownloadManager>.value(
          value: DownloadManager(),
        ),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Container(color: const Color(0xFF121212), child: child),
      ),
    ),
  );
}

void main() {
  group('SongCard', () {
    testWidgets('renders title and artist', (tester) async {
      final player = FakePlayer();
      await tester.pumpWidget(_wrap(
        SizedBox(
          width: 200,
          height: 260,
          child: SongCard(song: fakeSong('a1', title: 'Radio Ga Ga'), queue: const []),
        ),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Radio Ga Ga'), findsOneWidget);
      expect(find.text('Test Artist'), findsOneWidget);
    });

    testWidgets('tap calls playSong with the card song', (tester) async {
      final player = FakePlayer();
      final song = fakeSong('a1', title: 'Radio Ga Ga');
      await tester.pumpWidget(_wrap(
        SizedBox(
          width: 200,
          height: 260,
          child: SongCard(song: song, queue: const []),
        ),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Radio Ga Ga'));
      await tester.pump();

      expect(player.playSongCalls, 1);
      expect(player.lastPlayedSong?.id, 'a1');
    });

    testWidgets('shows loading spinner when isLoading', (tester) async {
      final player = FakePlayer();
      await tester.pumpWidget(_wrap(
        SizedBox(
          width: 200,
          height: 260,
          child: SongCard(
            song: fakeSong('a1'),
            queue: const [],
            isLoading: true,
          ),
        ),
        player,
      ));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });

  group('SongCardList', () {
    testWidgets('renders one card per song', (tester) async {
      final player = FakePlayer();
      final songs = [fakeSong('a1'), fakeSong('a2'), fakeSong('a3')];
      await tester.pumpWidget(_wrap(
        SongCardList(songs: songs),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(SongCard), findsNWidgets(3));
      expect(find.text('Song a1'), findsOneWidget);
      expect(find.text('Song a3'), findsOneWidget);
    });

    testWidgets('tapping a card plays that song with the list as queue',
        (tester) async {
      final player = FakePlayer();
      final songs = [fakeSong('a1'), fakeSong('a2')];
      await tester.pumpWidget(_wrap(
        SongCardList(songs: songs),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(find.text('Song a2'));
      await tester.pump();

      expect(player.playSongCalls, 1);
      expect(player.lastPlayedSong?.id, 'a2');
      // SongCard passes the list as queue so the session tracker can arm.
      expect(player.lastPlayedQueue, songs);
    });
  });

  group('RecentPlaylistsGrid', () {
    testWidgets('renders playlist name and song count', (tester) async {
      final player = FakePlayer();
      final playlist = Playlist(
        id: 'p1',
        name: 'queequeen',
        imageUrl: '',
        songs: [fakeSong('s1'), fakeSong('s2')],
      );
      await tester.pumpWidget(_wrap(
        RecentPlaylistsGrid(playlists: [playlist]),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('queequeen'), findsOneWidget);
      // "2 songs" localized string.
      expect(find.textContaining('2'), findsWidgets);
    });

    testWidgets('caps the grid at 10 playlists', (tester) async {
      final player = FakePlayer();
      final playlists = List.generate(
        14,
        (i) => Playlist(
            id: 'p$i', name: 'list $i', imageUrl: '', songs: const []),
      );
      await tester.pumpWidget(_wrap(
        RecentPlaylistsGrid(playlists: playlists),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 600));

      // Horizontal list builds lazily; scroll to the end to see the cap.
      await tester.scrollUntilVisible(
        find.text('list 9'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('list 9'), findsOneWidget);
      expect(find.text('list 10'), findsNothing);
    });

    testWidgets('tap opens the playlist bottom sheet', (tester) async {
      final player = FakePlayer();
      final playlist = Playlist(
        id: 'p1',
        name: 'queequeen',
        imageUrl: '',
        songs: [fakeSong('s1', title: 'Bohemian Rhapsody')],
      );
      await tester.pumpWidget(_wrap(
        RecentPlaylistsGrid(playlists: [playlist]),
        player,
        withDownloads: true,
      ));
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(find.text('queequeen'));
      await tester.pump(const Duration(milliseconds: 600));

      // Bottom sheet shows the playlist header and its songs.
      expect(find.text('Bohemian Rhapsody'), findsOneWidget);
    });

    testWidgets('bottom sheet play button plays the playlist', (tester) async {
      final player = FakePlayer();
      final playlist = Playlist(
        id: 'p1',
        name: 'queequeen',
        imageUrl: '',
        songs: [fakeSong('s1', title: 'Radio Ga Ga')],
      );
      await tester.pumpWidget(_wrap(
        RecentPlaylistsGrid(playlists: [playlist]),
        player,
        withDownloads: true,
      ));
      await tester.pump(const Duration(milliseconds: 600));

      await tester.tap(find.text('queequeen'));
      await tester.pump(const Duration(milliseconds: 600));

      await tester.ensureVisible(find.byIcon(Icons.play_arrow_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pump(const Duration(milliseconds: 600));

      expect(player.playSongCalls, 1);
      expect(player.lastPlayedSong?.id, 's1');
      expect(player.lastPlayedQueue?.length, 1);
    });
  });

  group('FastModeSection', () {
    testWidgets('idle state shows the new-vibe hero', (tester) async {
      final player = FakePlayer();
      await tester.pumpWidget(_wrap(
        SingleChildScrollView(child: FastModeSection()),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 900));

      expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
    });

    testWidgets('saved vibe shows the resume hero', (tester) async {
      final player = FakePlayer(
        lastSavedVibe: (vibeId: 'v1', subCategoryId: null),
        vibes: [
          const Vibe(
            id: 'v1',
            labelKey: 'vibe_chill',
            label: 'Chill',
            icon: '🎧',
            order: 0,
          ),
        ],
      );
      await tester.pumpWidget(_wrap(
        SingleChildScrollView(child: FastModeSection()),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 900));

      // Resume hero shows the vibe emoji.
      expect(find.text('🎧'), findsOneWidget);
    });

    testWidgets('active fast mode shows the full-screen player',
        (tester) async {
      // The full-screen player is designed for a real phone; use a tall
      // surface so its Column doesn't overflow in the test viewport.
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final player = FakePlayer(
        currentSong: fakeSong('a1', title: 'Now Playing'),
        isFastModeActive: true,
        activeVibeId: 'v1',
        vibes: [
          const Vibe(
            id: 'v1',
            labelKey: 'vibe_chill',
            label: 'Chill',
            icon: '🎧',
            order: 0,
          ),
        ],
      );
      await tester.pumpWidget(_wrap(
        FastModeSection(),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 900));

      expect(find.text('Now Playing'), findsOneWidget);
    });
  });
}
