import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show SemanticsBinding;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'services/error_reporting_service.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/app_localizations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'services/youtube_web_player.dart';
import 'firebase_options.dart';
import 'providers/music_player_provider.dart';
import 'providers/auth_provider.dart';
import 'providers/theme_provider.dart';
import 'providers/download_manager.dart';
import 'services/chunked_audio_downloader.dart';
import 'services/download_restore_service.dart';
import 'screens/home_screen.dart';
import 'screens/search_screen.dart';
import 'screens/library_screen.dart';
import 'screens/player_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/playlist_detail_screen.dart';
import 'models/music_models.dart' show SearchPlaylist;
import 'services/youtube_service.dart';
import 'services/update_service.dart';
import 'services/profile_service.dart';
import 'widgets/mini_equalizer.dart';
import 'widgets/mesh_gradient.dart';
import 'widgets/cached_thumb.dart';
import 'package:audio_session/audio_session.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Keep the semantics tree always on so UI-testing tools (Maestro,
  // uiautomator) can see widget labels without an accessibility client.
  SemanticsBinding.instance.ensureSemantics();

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  // Paint a dark loading screen IMMEDIATELY. The native launch theme is
  // white, and the awaits below (Firebase, WebView service, audio session)
  // take several seconds on a cold start — previously the app showed a
  // white screen for that whole time before its first Flutter frame.
  runApp(const BootSplashApp());

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // The Whisper model (~60 MB) is only needed for the optional Transcribe
  // action and is checked/downloaded on demand there. Do NOT touch it at
  // startup: hashing the 60 MB file on the UI isolate blocked the first
  // frame for seconds (white splash / ANR), and a missing model started a
  // 60 MB download whose synchronous writes also stalled the UI.

  if (defaultTargetPlatform == TargetPlatform.android) {
    // Initialize YouTube WebView player for background audio playback
    await YouTubeWebPlayer.instance.ensureReady();
  }

  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.music());

  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      await const MethodChannel('com.lxmw.musicapp/battery')
          .invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  // Global error handlers
  FlutterError.onError = (details) {
    ErrorReportingService.instance.report(
      error: details.exceptionAsString(),
      stackTrace: details.stack?.toString(),
      file: details.library,
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    ErrorReportingService.instance.report(
      error: error.toString(),
      stackTrace: stack.toString(),
    );
    return true;
  };

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
        ChangeNotifierProxyProvider<ThemeProvider, MusicPlayerProvider>(
          create: (_) => MusicPlayerProviderImpl(),
          update: (_, theme, player) {
            final impl = player as MusicPlayerProviderImpl;
            impl.setThemeProvider(theme);
            return impl;
          },
        ),
        ChangeNotifierProxyProvider<MusicPlayerProvider, AuthProvider>(
          create: (_) => AuthProvider(),
          update: (_, musicPlayer, auth) {
            final a = auth ?? AuthProvider();
            final impl = musicPlayer as MusicPlayerProviderImpl;
            impl.setAuthProvider(a);
            return a;
          },
        ),
        ChangeNotifierProxyProvider<AuthProvider, DownloadManager>(
          create: (_) => DownloadManager(
            chunkedDownloader: MethodChannelChunkedAudioDownloader(),
          )..init(),
          update: (_, auth, manager) {
            final m = manager ??
                (DownloadManager(
                  chunkedDownloader: MethodChannelChunkedAudioDownloader(),
                )..init());
            m.onSync = (song, downloaded) =>
                auth.syncDownload(song.serverId, downloaded);
            return m;
          },
        ),
      ],
      child: const MyApp(),
    ),
  );
}

/// First frame shown while [main] finishes the async service startup.
/// Mirrors the colors of the real [Initializer] so the hand-over is seamless.
class BootSplashApp extends StatelessWidget {
  const BootSplashApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Colors.black,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1DB954),
          brightness: Brightness.dark,
        ),
      ),
      home: const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<ThemeProvider>(
      builder: (context, theme, _) {
        return MaterialApp(
          title: 'Music App',
          debugShowCheckedModeBanner: false,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('en'),
            Locale('es'),
          ],
          theme: theme.getThemeData(),
          initialRoute: '/',
          routes: {
            '/': (context) => const Initializer(),
            '/home': (context) => const MainScreen(),
            '/onboarding': (context) => const OnboardingScreen(),
          },
          onGenerateRoute: (settings) {
            if (settings.name == '/playlist-detail') {
              final playlist = settings.arguments;
              if (playlist is SearchPlaylist) {
                return MaterialPageRoute<void>(
                  builder: (context) =>
                      PlaylistDetailScreen(playlist: playlist),
                );
              }
            }
            return null;
          },
        );
      },
    );
  }
}

class Initializer extends StatefulWidget {
  const Initializer({super.key});

  @override
  State<Initializer> createState() => _InitializerState();
}

class _InitializerState extends State<Initializer> {
  @override
  void initState() {
    super.initState();
    _checkOnboarding();
  }

  Future<void> _checkOnboarding() async {
    final onboarded = await ProfileService().isOnboarded();
    if (mounted) {
      if (onboarded) {
        Navigator.of(context).pushReplacementNamed('/home');
      } else {
        Navigator.of(context).pushReplacementNamed('/onboarding');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator()),
    );
  }
}

class MainScreen extends StatefulWidget {
  final YouTubeService? youtubeService;
  const MainScreen({super.key, this.youtubeService});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _currentIndex = 0;
  late final PageController _pageController;
  late final List<Widget> _screens;

  /// True while SearchScreen is "active" (results/query/focus) — the shell's
  /// back handler defers to the search screen in that case.
  final ValueNotifier<bool> _searchActive = ValueNotifier(false);
  String? _updateUrl;
  double? _downloadProgress;
  DateTime? _lastBackPress;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: 0);
    _screens = [
      HomeScreen(
          youtubeService: widget.youtubeService, isActive: _currentIndex == 0),
      SearchScreen(
          youtubeService: widget.youtubeService, activeNotifier: _searchActive),
      LibraryScreen(),
    ];
    UpdateService().checkForUpdate().then((url) {
      if (url != null && mounted) setState(() => _updateUrl = url);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final player =
          context.read<MusicPlayerProvider>() as MusicPlayerProviderImpl;
      player.setOnRateLimit(() {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(AppLocalizations.of(context)!.rateLimited),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
        ));
      });

      // Download restore: re-download the songs saved on the server (e.g.
      // first launch after signing in on a new device). Runs once per device;
      // no-op without a signed-in user and never blocks startup.
      unawaited(DownloadRestoreService().restoreIfNeeded(
        isSignedIn: context.read<AuthProvider>().isSignedIn,
        enqueueAll: (songs) =>
            context.read<DownloadManager>().enqueueAll(songs),
      ));
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<bool> _onWillPop() async {
    final player = context.read<MusicPlayerProvider>();
    if (player.isFastModeActive) {
      player.exitFastMode();
      return false;
    }
    // On Search with results/query/focus: let the search screen consume the
    // back press (its PopScope clears results) instead of jumping to Home.
    if (_currentIndex == 1 && _searchActive.value) {
      return false;
    }
    if (_currentIndex != 0) {
      _jumpToPage(0);
      return false;
    }
    final now = DateTime.now();
    if (_lastBackPress == null ||
        now.difference(_lastBackPress!) > const Duration(seconds: 2)) {
      _lastBackPress = now;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.exitConfirm),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return false;
    }
    return true;
  }

  void _jumpToPage(int index) {
    if (_currentIndex != index) {
      FocusScope.of(context).unfocus();
    }
    HapticFeedback.selectionClick();
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutQuart,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final player = context.watch<MusicPlayerProvider>();
    final isFastMode = player.isFastModeActive;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final shouldExit = await _onWillPop();
        if (shouldExit && context.mounted) {
          final player = context.read<MusicPlayerProvider>();
          if (player.isPlaying) {
            SystemNavigator.pop(animated: true);
          } else {
            SystemNavigator.pop();
          }
        }
      },
      child: Scaffold(
        extendBody: true,
        body: Stack(
          children: [
            if (!isFastMode) MeshGradient(color: theme.accentColor),
            Column(
              children: [
                if (!isFastMode && _updateUrl != null)
                  MaterialBanner(
                    backgroundColor:
                        Theme.of(context).colorScheme.primaryContainer,
                    content: _downloadProgress != null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(AppLocalizations.of(context)!
                                  .updateDownloading(
                                      (_downloadProgress! * 100).toInt())),
                              const SizedBox(height: 6),
                              LinearProgressIndicator(value: _downloadProgress),
                            ],
                          )
                        : Text(AppLocalizations.of(context)!.updateAvailable),
                    actions: _downloadProgress != null
                        ? [const SizedBox.shrink()]
                        : [
                            TextButton(
                              onPressed: () async {
                                setState(() => _downloadProgress = 0.0);
                                await UpdateService().downloadAndInstall(
                                  _updateUrl!,
                                  onProgress: (p) =>
                                      setState(() => _downloadProgress = p),
                                );
                                setState(() {
                                  _updateUrl = null;
                                  _downloadProgress = null;
                                });
                              },
                              child: Text(
                                  AppLocalizations.of(context)!.updateButton),
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _updateUrl = null),
                              child: Text(
                                  AppLocalizations.of(context)!.updateDismiss),
                            ),
                          ],
                  ),
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (index) {
                      FocusScope.of(context).unfocus();
                      setState(() => _currentIndex = index);
                    },
                    physics: isFastMode
                        ? const NeverScrollableScrollPhysics()
                        : const BouncingScrollPhysics(),
                    children: _screens,
                  ),
                ),
              ],
            ),
            if (!isFastMode)
              Positioned(
                left: 12, right: 12,
                bottom: 100, // Adjusted bottom for better spacing
                child: Consumer<MusicPlayerProvider>(
                  builder: (context, player, child) {
                    if (player.currentSong == null || player.isFastModeActive) {
                      return const SizedBox.shrink();
                    }
                    return _buildMiniPlayer(player);
                  },
                ),
              ),
            if (!isFastMode)
              Positioned(
                left: 20,
                right: 20,
                bottom: 24,
                child: _buildFloatingNavBar(theme),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingNavBar(ThemeProvider theme) {
    return Container(
      height: 68,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(34),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.6),
              blurRadius: 30,
              offset: const Offset(0, 12)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(34),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Container(
            color: Colors.white.withValues(alpha: 0.08),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Stack(
              children: [
                AnimatedAlign(
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOutBack,
                  alignment: Alignment(-1.0 + (_currentIndex * 1.0), 0.0),
                  child: FractionallySizedBox(
                    widthFactor: 1 / 3,
                    child: Center(
                      child: Container(
                        width: 58,
                        height: 48,
                        decoration: BoxDecoration(
                          color: theme.accentColor
                              .withValues(alpha: 0.25), // Increased vibrancy
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                              color: theme.accentColor.withValues(alpha: 0.3),
                              width: 1.5),
                          boxShadow: [
                            BoxShadow(
                                color: theme.accentColor.withValues(alpha: 0.2),
                                blurRadius: 10),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Row(
                    children: [
                      _navItem(0, Icons.home_rounded, Icons.home_outlined),
                      _navItem(1, Icons.search_rounded, Icons.search_outlined),
                      _navItem(2, Icons.library_music_rounded,
                          Icons.library_music_outlined),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(int index, IconData activeIcon, IconData inactiveIcon) {
    final isSelected = _currentIndex == index;
    final color =
        isSelected ? Colors.white : Colors.white.withValues(alpha: 0.4);
    const labels = ['Home', 'Search', 'Library'];

    return Expanded(
      child: GestureDetector(
        onTap: () => _jumpToPage(index),
        behavior: HitTestBehavior.opaque,
        child: Semantics(
          label: labels[index],
          button: true,
          selected: isSelected,
          child: Center(
            child: Icon(isSelected ? activeIcon : inactiveIcon,
                color: color, size: 28),
          ),
        ),
      ),
    );
  }

  Widget _buildMiniPlayer(MusicPlayerProvider player) {
    final theme = Theme.of(context);
    final song = player.currentSong!;
    final progress = player.totalDuration.inSeconds > 0
        ? (player.currentPosition.inSeconds / player.totalDuration.inSeconds)
            .clamp(0.0, 1.0)
        : 0.0;

    return Semantics(
      label: 'Open player',
      button: true,
      child: GestureDetector(
        onTap: () => Navigator.push(
          context,
          PageRouteBuilder(
            pageBuilder: (context, animation, secondaryAnimation) =>
                const PlayerScreen(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
              return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                            begin: const Offset(0, 0.05), end: Offset.zero)
                        .animate(animation),
                    child: child,
                  ));
            },
          ),
        ),
        onHorizontalDragEnd: (details) {
          if (details.primaryVelocity == null) return;
          if (details.primaryVelocity! < -300) {
            HapticFeedback.mediumImpact();
            player.nextSong();
          } else if (details.primaryVelocity! > 300) {
            HapticFeedback.mediumImpact();
            player.previousSong();
          }
        },
        child: Container(
          height: 72,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 25,
                  offset: const Offset(0, 8)),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
              child: Container(
                color: Colors.white.withValues(alpha: 0.1),
                child: Stack(
                  children: [
                    // ENHANCED LIQUID PROGRESS
                    Positioned.fill(
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: progress,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                theme.colorScheme.primary
                                    .withValues(alpha: 0.3),
                                theme.colorScheme.primary
                                    .withValues(alpha: 0.1),
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          Hero(
                            tag: 'player_art',
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                boxShadow: [
                                  BoxShadow(
                                      color: Colors.black26, blurRadius: 8)
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: CachedThumb(
                                  imageUrl: song.imageUrl,
                                  width: 48,
                                  height: 48,
                                  fallback: Container(
                                    width: 48,
                                    height: 48,
                                    color: Colors.grey[800],
                                    child:
                                        const Icon(Icons.music_note, size: 24),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  song.title,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 14,
                                      letterSpacing: -0.4),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  song.artist,
                                  style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.5),
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ],
                            ),
                          ),
                          if (player.isPlaying)
                            Padding(
                              padding: const EdgeInsets.only(right: 16),
                              child: MiniEqualizer(
                                  isPlaying: true,
                                  color: theme.colorScheme.primary),
                            ),
                          IconButton(
                            icon: Icon(
                                player.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 36,
                                color: Colors.white),
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              player.isPlaying
                                  ? player.pause()
                                  : player.resume();
                            },
                          ),
                        ],
                      ),
                    ),
                    // BRIGHT LASER PROGRESS LINE
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: progress,
                        child: Container(
                          height: 3.5,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(2),
                            boxShadow: [
                              BoxShadow(
                                  color: theme.colorScheme.primary,
                                  blurRadius: 10,
                                  spreadRadius: 1),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
