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
import 'package:music_app/screens/search_screen.dart';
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

/// Builds a [YouTubeService] whose server search returns [result] (empty
/// server result falls through to the gateway, which returns [videos]).
YouTubeService _service({MusicSearchResult? serverResult}) {
  final server = MockMusicServerService();
  when(server.searchSongs(any, force: anyNamed('force')))
      .thenAnswer((_) async => serverResult ?? const MusicSearchResult());
  final gateway = MockYoutubeGateway();
  when(gateway.search(any, limit: anyNamed('limit')))
      .thenAnswer((_) async => []);
  return YouTubeService(server: server, gateway: gateway);
}

/// testWidgets wrapper that serves a 1x1 PNG for every Image.network request
/// (the test binding's default client returns 400, and the error placeholder
/// renders unconstrained and overflows). The override is reset in a finally
/// INSIDE the test body — the framework's painting-var invariant check runs
/// before addTearDown/tearDown callbacks.
void _testSearch(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    // Clear the image cache: a failed load from a previous test would
    // otherwise keep rendering the unconstrained error placeholder.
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

Future<void> _pumpSearch(WidgetTester tester, FakePlayer player,
    {YouTubeService? service}) async {
  // Results layout is designed for a phone screen; the default 800x600
  // test surface overflows.
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_wrap(SearchScreen(youtubeService: service ?? _service()), player));
  // MeshGradient animates forever — fixed pumps.
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  _testSearch('renders the search bar with hint', (tester) async {
    final player = FakePlayer();
    await _pumpSearch(tester, player);

    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
  });

  _testSearch('searching shows results with top result and song tiles',
      (tester) async {
    final player = FakePlayer();
    final songs = [
      fakeSong('s1', title: 'Bohemian Rhapsody'),
      fakeSong('s2', title: 'Radio Ga Ga'),
    ];
    final service = _service(
      serverResult: MusicSearchResult(songs: songs),
    );
    await _pumpSearch(tester, player, service: service);

    await _search(tester, 'queen');
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Bohemian Rhapsody'), findsOneWidget);
    expect(find.text('Radio Ga Ga'), findsOneWidget);
    expect(player.savedSearches, contains('queen'));
  });

  _testSearch('top result tap plays the song with the query', (tester) async {
    final player = FakePlayer();
    final songs = [fakeSong('s1', title: 'Bohemian Rhapsody')];
    final service = _service(serverResult: MusicSearchResult(songs: songs));
    await _pumpSearch(tester, player, service: service);

    await _search(tester, 'queen');
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Bohemian Rhapsody'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(player.playSongCalls, 1);
    expect(player.lastPlayedSong?.id, 's1');
  });

  _testSearch('clear button resets the search', (tester) async {
    final player = FakePlayer();
    final songs = [fakeSong('s1', title: 'Bohemian Rhapsody')];
    final service = _service(serverResult: MusicSearchResult(songs: songs));
    await _pumpSearch(tester, player, service: service);

    await _search(tester, 'queen');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Bohemian Rhapsody'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Bohemian Rhapsody'), findsNothing);
  });

  _testSearch('filter chips appear when multiple result types exist',
      (tester) async {
    final player = FakePlayer();
    final service = _service(
      serverResult: MusicSearchResult(
        songs: [fakeSong('s1', title: 'Song A')],
        mixes: [fakeSong('m1', title: 'Mix A')],
      ),
    );
    await _pumpSearch(tester, player, service: service);

    await _search(tester, 'queen');
    await tester.pump(const Duration(milliseconds: 300));

    // Overview + songs + mixes chips.
    expect(find.byType(ChoiceChip), findsAtLeastNWidgets(3));
  });

  _testSearch('mixes section renders mix tiles', (tester) async {
    final player = FakePlayer();
    final service = _service(
      serverResult: MusicSearchResult(
        songs: [fakeSong('s1', title: 'Song A')],
        mixes: [fakeSong('m1', title: 'Mix A')],
      ),
    );
    await _pumpSearch(tester, player, service: service);

    await _search(tester, 'queen');
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Mix A'), findsOneWidget);
  });
}
