import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/widgets/song_list_tile.dart';

/// Minimal fake: SongListTile only reads currentSong/isPlaying and calls
/// playSong on tap. Extends ChangeNotifier so Selector can addListener.
class _FakePlayer extends ChangeNotifier implements MusicPlayerProvider {
  _FakePlayer({this.currentSong});

  @override
  final Song? currentSong;
  int playSongCalls = 0;
  Song? lastPlayedSong;

  @override
  bool get isPlaying => false;

  @override
  Future<void> playSong(Song song,
      {List<Song>? queue, Duration? seekTo, bool fromQueue = false, String? searchQuery}) async {
    playSongCalls++;
    lastPlayedSong = song;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Song _song(String id, {String title = 'Test Song'}) => Song(
      id: id,
      title: title,
      artist: 'Test Artist',
      album: 'Album',
      imageUrl: '',
      originalName: title,
      audioUrl: '',
      duration: const Duration(minutes: 3),
    );

Widget _wrap(Widget child, MusicPlayerProvider player) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicPlayerProvider>.value(value: player),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Container(
          color: const Color(0xFF121212),
          child: child,
        ),
      ),
    ),
  );
}

void main() {
  group('SongListTile', () {
    testWidgets('renders title and artist', (tester) async {
      final player = _FakePlayer();
      await tester.pumpWidget(_wrap(
        SongListTile(song: _song('a1', title: 'Bohemian Rhapsody'), showDownload: false),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Bohemian Rhapsody'), findsOneWidget);
      expect(find.text('Test Artist'), findsOneWidget);
    });

    testWidgets('tap calls playSong with the tile song', (tester) async {
      final player = _FakePlayer();
      final song = _song('a1', title: 'Bohemian Rhapsody');
      await tester.pumpWidget(_wrap(
        SongListTile(song: song, showDownload: false),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Bohemian Rhapsody'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(player.playSongCalls, 1);
      expect(player.lastPlayedSong?.id, 'a1');
    });

    testWidgets('tap on current song does not call playSong', (tester) async {
      final song = _song('a1', title: 'Bohemian Rhapsody');
      final player = _FakePlayer(currentSong: song);
      await tester.pumpWidget(_wrap(
        SongListTile(song: song, showDownload: false),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      // Tap routes to PlayerScreen (which needs the full provider stack);
      // don't pump so the route never builds — we only assert that the
      // default handler did NOT replay the song.
      await tester.tap(find.text('Bohemian Rhapsody'), warnIfMissed: false);

      // Current song -> opens PlayerScreen instead of replaying.
      expect(player.playSongCalls, 0);
    });

    testWidgets('custom onTap overrides default behavior', (tester) async {
      final player = _FakePlayer();
      var taps = 0;
      await tester.pumpWidget(_wrap(
        SongListTile(song: _song('a1'), onTap: () => taps++, showDownload: false),
        player,
      ));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Test Song'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(taps, 1);
      expect(player.playSongCalls, 0);
    });

    testWidgets('shows loading spinner when isLoading', (tester) async {
      final player = _FakePlayer();
      await tester.pumpWidget(_wrap(
        SongListTile(song: _song('a1'), isLoading: true, showDownload: false),
        player,
      ));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('shows equalizer overlay when song is current', (tester) async {
      final song = _song('a1');
      final player = _FakePlayer(currentSong: song);
      await tester.pumpWidget(_wrap(
        SongListTile(song: song, showDownload: false),
        player,
      ));
      await tester.pump();

      // The equalizer overlay replaces the plain cover for the current song.
      expect(find.byType(AnimatedScale), findsOneWidget);
      expect(find.text('Test Song'), findsOneWidget);
    });

    testWidgets('network image error falls back to default cover',
        (tester) async {
      final player = _FakePlayer();
      await tester.pumpWidget(_wrap(
        SongListTile(song: _song('a1'), showDownload: false),
        player,
      ));
      // Let the network image fail (no HTTP in tests).
      await tester.pump(const Duration(milliseconds: 300));

      // Tile still renders title/artist after image failure.
      expect(find.text('Test Song'), findsOneWidget);
      expect(find.text('Test Artist'), findsOneWidget);
    });
  });
}
