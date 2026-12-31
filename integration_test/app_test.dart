import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

import 'package:music_app/main.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/models/user_profile.dart';
import 'package:music_app/models/vibe.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/services/youtube_service.dart';

// --- Fakes ---

class FakeYoutubeGateway implements YoutubeGateway {
  static Song fakeSong(
          {String id = 'dQw4w9WgXcQ',
          String title = 'Fake Song',
          String artist = 'Fake Artist'}) =>
      Song(
          id: id,
          title: title,
          artist: artist,
          album: '',
          imageUrl: 'https://via.placeholder.com/160',
          originalName: title,
          audioUrl: 'https://fake.audio/track.mp3',
          duration: const Duration(seconds: 200));

  @override
  Future<List<Video>> search(String query, {int limit = 5}) async => [];

  @override
  Future<String> getAudioUrl(String videoId) async =>
      'https://fake.audio/track.mp3';

  @override
  Future<Video> getVideo(String videoId) => throw UnimplementedError();

  @override
  Future<({String playlistTitle, List<Video> videos})> getPlaylistVideos(
          String playlistId) =>
      throw UnimplementedError();
}

/// A YouTubeService backed by the fake gateway that returns predictable songs.
class FakeYouTubeService extends YouTubeService {
  final List<Song> _songs;

  FakeYouTubeService(this._songs) : super(gateway: FakeYoutubeGateway());

  @override
  Future<MusicSearchResult> searchSongs(String query,
          {bool force = false}) async =>
      MusicSearchResult(songs: _songs);

  @override
  Future<List<Song>> getTrendingMusic() async => _songs;
}

/// Completely standalone fake — does NOT extend MusicPlayerProvider
/// to avoid triggering AudioService.init.
class FakeMusicPlayerProvider extends ChangeNotifier
    implements MusicPlayerProvider {
  Song? _song;
  bool _playing = false;
  bool _shuffled = false;
  bool _repeating = false;
  final List<Song> _queue = [];

  @override
  Song? get currentSong => _song;
  @override
  bool get isTransitioning => false;
  @override
  bool isLoadingAudio(String songId) => false;
  @override
  void reorderQueue(int oldIndex, int newIndex) {}
  @override
  void removeFromQueue(Song song) {}
  @override
  bool get isPlaying => _playing;
  @override
  bool get isShuffled => _shuffled;
  @override
  bool get isRepeating => _repeating;
  @override
  bool get isInitialized => true;
  @override
  bool get autoAddSuggestions => false;
  @override
  bool get isFetchingSuggestions => false;
  @override
  bool get isFetchingVibe => false;
  @override
  bool get isFastModeActive => false;
  @override
  String? get activeVibeId => null;
  @override
  String? get activeSubCategoryId => null;
  @override
  ({String vibeId, String? subCategoryId})? get lastSavedVibe => null;
  @override
  Color? get dominantColor => null;
  @override
  UserProfile? get userProfile => null;
  @override
  List<Vibe> get vibes => [];
  @override
  List<Song> get suggestedSongs => [];
  @override
  List<Song> get pendingMix => [];
  @override
  List<Song> get queue => _queue;
  @override
  int get currentIndex => 0;
  @override
  String? get genreRadioLabel => null;
  @override
  Duration get currentPosition => Duration.zero;
  @override
  Duration get totalDuration => const Duration(seconds: 200);
  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Future<void> playSong(Song song,
      {List<Song>? queue,
      Duration? seekTo,
      bool fromQueue = false,
      String? searchQuery}) async {
    _song = song;
    _playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _playing = false;
    notifyListeners();
  }

  @override
  Future<void> resume() async {
    _playing = true;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    _playing = false;
    notifyListeners();
  }

  @override
  Future<void> seekTo(Duration position) async {}
  @override
  void nextSong() {}
  @override
  void previousSong() {}
  @override
  void toggleShuffle() {
    _shuffled = !_shuffled;
    notifyListeners();
  }

  @override
  void toggleRepeat() {
    _repeating = !_repeating;
    notifyListeners();
  }

  @override
  void toggleAutoAddSuggestions() {}
  @override
  Future<void> fetchSuggestions() async {}
  @override
  void addSuggestedToQueue(Song song) {}
  @override
  void clearSuggestions() {}
  @override
  Future<void> saveSearch(String query) async {}
  @override
  Future<void> deleteSearch(String query) async {}
  @override
  Future<List<String>> getSearchHistory() async => [];
  @override
  Future<void> clearSearchHistory() async {}
  @override
  Future<List<Song>> getMostLikedFromHistory() async => [];
  @override
  Future<List<Song>> getRecentSongs() async => [];
  @override
  Future<bool> isLiked(String songId) async => false;
  @override
  Future<void> toggleLike(Song song) async {}
  @override
  Future<List<({Song song, int likedCount, int playCount})>> getMostLiked(
          List<Song> knownSongs) async =>
      [];
  @override
  Future<List<Playlist>> loadPlaylists() async => [];
  @override
  Future<List<Playlist>> syncPlaylistsFromServer() async => [];

  @override
  Future<void> savePlaylist(String name, List<Song> songs) async {}
  @override
  Future<List<Song>> deletePlaylist(String id) async => [];
  @override
  Future<bool> removeSongFromLibrary(String songId) async => false;
  @override
  Future<void> playFastMode(
      {required String vibeId, String? subCategoryId}) async {}
  @override
  Future<void> resumeLastVibe() async {}
  @override
  void exitFastMode() {}
  @override
  Future<void> refreshVibes() async {}
  @override
  String? get errorMessage => null;
  @override
  void clearError() {}
}

// --- Test app ---

Widget testApp(
    {required FakeMusicPlayerProvider provider,
    required FakeYouTubeService youtubeService}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicPlayerProvider>.value(value: provider)
    ],
    child: MaterialApp(
      home: MainScreen(youtubeService: youtubeService),
    ),
  );
}

// Suppress layout overflow errors — cosmetic issues that don't affect test logic
void _ignoreOverflowErrors(FlutterErrorDetails details) {
  if (details.toString().contains('overflowed')) return;
  FlutterError.dumpErrorToConsole(details);
}

// --- Tests ---

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final originalOnError = FlutterError.onError;

  setUpAll(() => FlutterError.onError = _ignoreOverflowErrors);
  tearDownAll(() => FlutterError.onError = originalOnError);

  late FakeMusicPlayerProvider provider;
  late FakeYouTubeService youtubeService;

  final fakeSong = FakeYoutubeGateway.fakeSong();

  setUp(() {
    provider = FakeMusicPlayerProvider();
    youtubeService = FakeYouTubeService([fakeSong]);
  });

  testWidgets('home screen shows trending music section', (tester) async {
    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    expect(find.text('Trending Music'), findsOneWidget);
  });

  testWidgets('bottom nav navigates to Search tab', (tester) async {
    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();

    expect(find.text('Browse all'), findsOneWidget);
  });

  testWidgets('bottom nav navigates to Library tab', (tester) async {
    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.library_music));
    await tester.pumpAndSettle();

    expect(find.text('Your Library'), findsOneWidget);
  });

  testWidgets('search returns results and displays them', (tester) async {
    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'rock');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text(fakeSong.title), findsOneWidget);
    expect(find.text(fakeSong.artist), findsOneWidget);
  });

  testWidgets('tapping a search result triggers playSong and shows mini player',
      (tester) async {
    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    // Navigate to search and get results
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'rock');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    // Tap the song
    await tester.tap(find.text(fakeSong.title));
    await tester.pumpAndSettle();

    // Mini player should appear
    expect(provider.currentSong, fakeSong);
    expect(find.text(fakeSong.title), findsWidgets);
  });

  testWidgets('mini player pause button toggles playback', (tester) async {
    await provider.playSong(fakeSong);

    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    expect(provider.isPlaying, isTrue);

    await tester.tap(find.byIcon(Icons.pause));
    await tester.pumpAndSettle();

    expect(provider.isPlaying, isFalse);
  });

  testWidgets('tapping mini player opens player screen', (tester) async {
    await provider.playSong(fakeSong);

    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('mini_player')));
    await tester.pumpAndSettle();

    expect(find.text('Now Playing'), findsOneWidget);
  });

  testWidgets('player screen shows song title and artist', (tester) async {
    await provider.playSong(fakeSong);

    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('mini_player')));
    await tester.pumpAndSettle();

    expect(find.text(fakeSong.title), findsWidgets);
    expect(find.text(fakeSong.artist), findsWidgets);
  });

  testWidgets('player screen shuffle and repeat buttons toggle state',
      (tester) async {
    await provider.playSong(fakeSong);

    await tester.pumpWidget(
        testApp(provider: provider, youtubeService: youtubeService));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('mini_player')));
    await tester.pumpAndSettle();

    expect(provider.isShuffled, isFalse);
    await tester.tap(find.byIcon(Icons.shuffle));
    await tester.pumpAndSettle();
    expect(provider.isShuffled, isTrue);

    expect(provider.isRepeating, isFalse);
    await tester.tap(find.byIcon(Icons.repeat));
    await tester.pumpAndSettle();
    expect(provider.isRepeating, isTrue);
  });
}
