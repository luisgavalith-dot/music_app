import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/providers/theme_provider.dart';
import 'package:music_app/screens/home_screen.dart';
import 'package:music_app/widgets/fast_mode_section.dart';
import 'package:music_app/services/youtube_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_player.dart';
import '../services/youtube_service_test.mocks.dart';

/// 1x1 transparent PNG served for every image request so `Image.network`
/// doesn't render its (unconstrained) error placeholder in tests.
final Uint8List _transparentPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
]);

class _FakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent = 'test';

  @override
  void addCredentials(Uri url, String realm, HttpClientCredentials credentials) {}

  @override
  void addProxyCredentials(
      String host, int port, String realm, HttpClientCredentials credentials) {}

  @override
  void close({bool force = false}) {}

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest(url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.url);

  final Uri url;

  @override
  Future<HttpClientResponse> get done => Future.value(_FakeResponse(url));

  @override
  Future<HttpClientResponse> close() => Future.value(_FakeResponse(url));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.url);

  final Uri url;

  @override
  int get statusCode => 200;

  @override
  int get contentLength => _transparentPng.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_transparentPng).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// testWidgets wrapper that serves a 1x1 PNG for every Image.network request
/// and resets the override inside the test body (the framework's painting-var
/// invariant check runs before tearDown callbacks).
void _testHome(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    imageCache.clear();
    imageCache.clearLiveImages();
    debugNetworkImageHttpClientProvider = () => _FakeHttpClient();
    try {
      await body(tester);
    } finally {
      debugNetworkImageHttpClientProvider = null;
    }
  });
}

YouTubeService _service({
  List<Song> trending = const [],
  List<Song> suggestions = const [],
}) {
  final server = MockMusicServerService();
  when(server.getTrending(
    limit: anyNamed('limit'),
    genres: anyNamed('genres'),
  )).thenAnswer((_) async => trending);
  // getSuggestionsFromHistory searches per-artist via searchSongs.
  when(server.searchSongs(any, force: anyNamed('force'))).thenAnswer(
    (_) async => MusicSearchResult(songs: suggestions),
  );
  final gateway = MockYoutubeGateway();
  when(gateway.search(any, limit: anyNamed('limit')))
      .thenAnswer((_) async => []);
  return YouTubeService(server: server, gateway: gateway);
}

Widget _wrap(Widget child, FakePlayer player) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicPlayerProvider>.value(value: player),
      ChangeNotifierProvider<AuthProvider>.value(value: FakeAuthProvider()),
      ChangeNotifierProvider<ThemeProvider>.value(value: ThemeProvider()),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    ),
  );
}

Future<void> _pumpHome(WidgetTester tester, FakePlayer player,
    {YouTubeService? service}) async {
  // Tall surface so every section of the CustomScrollView is built
  // (SliverList builds lazily — sections below the fold don't exist
  // otherwise).
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
      _wrap(HomeScreen(youtubeService: service ?? _service()), player));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  _testHome('fast mode active shows the FastModeSection instead of home',
      (tester) async {
    final player = FakePlayer()..activateFastMode();
    await _pumpHome(tester, player);

    expect(find.byType(FastModeSection), findsOneWidget);
  });

  _testHome('renders trending songs from the service', (tester) async {
    final server = MockMusicServerService();
    when(server.getTrending(
      limit: anyNamed('limit'),
      genres: anyNamed('genres'),
    )).thenAnswer((_) async => [fakeSong('t1', title: 'Trending Hit')]);
    when(server.searchSongs(any, force: anyNamed('force')))
        .thenAnswer((_) async => const MusicSearchResult());
    final gateway = MockYoutubeGateway();
    when(gateway.search(any, limit: anyNamed('limit')))
        .thenAnswer((_) async => []);
    final service = YouTubeService(server: server, gateway: gateway);
    final player = FakePlayer();
    await _pumpHome(tester, player, service: service);
    await tester.pump(const Duration(milliseconds: 300));

    verify(server.getTrending(limit: 20, genres: []));
    expect(find.text('Trending Hit'), findsOneWidget);
  });

  _testHome('renders suggested songs', (tester) async {
    final service = _service(
      trending: [fakeSong('t1', title: 'Trending Hit')],
      suggestions: [fakeSong('s1', title: 'Suggested Pick')],
    );
    final player = FakePlayer();
    await _pumpHome(tester, player, service: service);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Suggested Pick'), findsOneWidget);
  });

  _testHome('renders recent playlists from the player', (tester) async {
    final player = FakePlayer()
      ..playlists = [
        Playlist(
          id: 'p1',
          name: 'Road Trip',
          imageUrl: 'https://example.com/p.jpg',
          songs: const [],
        ),
      ];
    await _pumpHome(tester, player);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Road Trip'), findsOneWidget);
  });

  _testHome('tapping a trending song plays it', (tester) async {
    final service = _service(
      trending: [fakeSong('t1', title: 'Trending Hit')],
    );
    final player = FakePlayer();
    await _pumpHome(tester, player, service: service);
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Trending Hit'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(player.playSongCalls, 1);
    expect(player.lastPlayedSong?.id, 't1');
  });
}
