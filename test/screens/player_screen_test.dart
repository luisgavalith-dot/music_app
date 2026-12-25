import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/providers/download_manager.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/providers/theme_provider.dart';
import 'package:music_app/screens/player_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_player.dart';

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
void _testPlayer(String name, Future<void> Function(WidgetTester) body) {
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

Widget _wrap(Widget child, FakePlayer player) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MusicPlayerProvider>.value(value: player),
      ChangeNotifierProvider<AuthProvider>.value(value: FakeAuthProvider()),
      ChangeNotifierProvider<ThemeProvider>.value(value: ThemeProvider()),
      ChangeNotifierProvider<DownloadManager>.value(value: DownloadManager()),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    ),
  );
}

Future<void> _pumpPlayer(WidgetTester tester, FakePlayer player) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_wrap(const PlayerScreen(), player));
  // Background/pulse controllers animate forever — fixed pumps.
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  _testPlayer('shows the no-song message when nothing is playing',
      (tester) async {
    await _pumpPlayer(tester, FakePlayer());

    expect(find.text('No song playing'), findsOneWidget);
  });

  _testPlayer('renders the current song title and artist', (tester) async {
    final player = FakePlayer(
      currentSong: fakeSong('s1', title: 'Bohemian Rhapsody'),
    );
    await _pumpPlayer(tester, player);

    expect(find.text('Bohemian Rhapsody'), findsOneWidget);
    expect(find.text('Test Artist'), findsOneWidget);
  });

  _testPlayer('shows a play button when paused', (tester) async {
    final player = FakePlayer(
      currentSong: fakeSong('s1', title: 'Bohemian Rhapsody'),
    );
    await _pumpPlayer(tester, player);

    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
  });

  _testPlayer('shows a pause button when playing', (tester) async {
    final player = FakePlayer(
      currentSong: fakeSong('s1', title: 'Bohemian Rhapsody'),
      isPlaying: true,
    );
    await _pumpPlayer(tester, player);

    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
  });

  _testPlayer('next button calls skipNext', (tester) async {
    final player = FakePlayer(
      currentSong: fakeSong('s1', title: 'Bohemian Rhapsody'),
    );
    await _pumpPlayer(tester, player);

    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await tester.pump(const Duration(milliseconds: 300));

    expect(player.nextSongCalls, 1);
  });

  _testPlayer('previous button calls skipPrevious', (tester) async {
    final player = FakePlayer(
      currentSong: fakeSong('s1', title: 'Bohemian Rhapsody'),
    );
    await _pumpPlayer(tester, player);

    await tester.tap(find.byIcon(Icons.skip_previous_rounded));
    await tester.pump(const Duration(milliseconds: 300));

    expect(player.previousSongCalls, 1);
  });
}
