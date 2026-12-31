import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/main.dart';
import 'package:music_app/firebase_options.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/models/user_profile.dart';
import 'package:music_app/models/vibe.dart';
import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/providers/download_manager.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/services/audio_stream_resolver.dart';
import 'package:music_app/services/youtube_service.dart';

// --- Fakes (same shape as app_test.dart) ---

class FakeYoutubeGateway implements YoutubeGateway {
  static Song fakeSong({
    String id = 'dQw4w9WgXcQ',
    String title = 'Fake Song',
    String artist = 'Fake Artist',
  }) =>
      Song(
        id: id,
        title: title,
        artist: artist,
        album: '',
        imageUrl: 'https://via.placeholder.com/160',
        originalName: title,
        audioUrl: 'https://fake.audio/track.mp3',
        duration: const Duration(seconds: 200),
      );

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

// --- Share fake ---

class FakeSharePlatform extends SharePlatform {
  final List<XFile> sharedFiles = [];
  String? sharedText;

  @override
  Future<ShareResult> shareXFiles(
    List<XFile> files, {
    String? subject,
    String? text,
    Rect? sharePositionOrigin,
    List<String>? fileNameOverrides,
  }) async {
    sharedFiles.addAll(files);
    sharedText = text;
    return const ShareResult('mock', ShareResultStatus.success);
  }
}

// --- Download fakes ---

class _FakeResolver implements AudioStreamResolver {
  @override
  Future<ResolvedAudioStream> resolve(String videoId,
      {int maxBitrateKbps = 0}) async {
    return const ResolvedAudioStream(
      url: 'https://fake.audio/track.mp3',
      mimeType: 'audio/mp4',
      bitrate: 128000,
      itag: 140,
    );
  }
}

class _FakeClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream.value(List.generate(64 * 1024, (i) => 0xAB)),
      200,
      contentLength: 64 * 1024,
    );
  }
}

// --- Test app ---

Widget testApp({
  required FakeMusicPlayerProvider provider,
  required FakeYouTubeService youtubeService,
  required DownloadManager downloads,
  required AuthProvider auth,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicPlayerProvider>.value(value: provider),
      ChangeNotifierProvider<DownloadManager>.value(value: downloads),
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      home: MainScreen(youtubeService: youtubeService),
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FakeMusicPlayerProvider provider;
  late FakeYouTubeService youtubeService;
  late DownloadManager downloads;
  late FakeSharePlatform share;
  late AuthProvider auth;

  final fakeSong = FakeYoutubeGateway.fakeSong(
    id: 'journey_song_1',
    title: 'Journey Song',
    artist: 'Journey Artist',
  );

  setUpAll(() async {
    // AuthProvider touches FirebaseAuth.instance at construction.
    await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform);
  });

  setUp(() {
    provider = FakeMusicPlayerProvider();
    youtubeService = FakeYouTubeService([fakeSong]);
    downloads = DownloadManager(
      resolver: _FakeResolver(),
      clientFactory: () => _FakeClient(),
    );
    auth = AuthProvider();
    share = FakeSharePlatform();
    SharePlatform.instance = share;
  });

  testWidgets(
      'full user journey: browse → search → play → player → download → share',
      (tester) async {
    await tester.pumpWidget(testApp(
      provider: provider,
      youtubeService: youtubeService,
      downloads: downloads,
      auth: auth,
    ));
    await tester.pumpAndSettle();

    // 1. Home: trending music visible
    expect(find.text('Trending Music'), findsOneWidget);

    // 2. Navigate to Search
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();

    // 3. Search for a song
    await tester.enterText(find.byType(TextField), 'journey');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Journey Song'), findsOneWidget);

    // 4. Tap result → mini player appears
    await tester.tap(find.text('Journey Song'));
    await tester.pumpAndSettle();
    expect(provider.currentSong, fakeSong);
    expect(provider.isPlaying, isTrue);

    // 5. Open player screen
    await tester.tap(find.byKey(const Key('mini_player')));
    await tester.pumpAndSettle();
    expect(find.text('Now Playing'), findsOneWidget);
    expect(find.text('Journey Song'), findsWidgets);

    // 6. Toggle shuffle and repeat
    await tester.tap(find.byIcon(Icons.shuffle));
    await tester.pumpAndSettle();
    expect(provider.isShuffled, isTrue);
    await tester.tap(find.byIcon(Icons.repeat));
    await tester.pumpAndSettle();
    expect(provider.isRepeating, isTrue);

    // 7. Back to main tabs
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 8. Library tab
    await tester.tap(find.byIcon(Icons.library_music));
    await tester.pumpAndSettle();
    expect(find.text('Your Library'), findsOneWidget);

    // 9. Download the song from its row
    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pumpAndSettle();
    expect(downloads.statusFor('journey_song_1'), DownloadStatus.completed);

    // 10. Open song options and share the file
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share song file'));
    await tester.pumpAndSettle();

    // 11. Share invoked with a friendly "Title - Artist" filename
    expect(share.sharedFiles, isNotEmpty);
    expect(share.sharedFiles.first.name,
        contains('Journey Song - Journey Artist'));
  });
}
