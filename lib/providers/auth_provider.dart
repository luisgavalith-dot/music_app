import "package:music_app/utils/logger.dart";
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';

// TODO: Replace with FirebaseAuth.instance.currentUser?.getIdToken() once Firebase is set up
class AuthProvider extends ChangeNotifier {
  final FirebaseAuth _auth;
  final GoogleSignIn _googleSignIn;
  final ApiService _api;

  /// Dependencies are injectable so tests can supply mocks instead of
  /// touching the real Firebase/Google plugins (which require platform
  /// channels that are unavailable in widget tests).
  // TEMP DEBUG BYPASS: fake signed-in state so all flows (download, sync UI,
  // admin tools) can be exercised without Firebase OAuth configured locally.
  // NOT FOR COMMIT — revert to false / remove before shipping.
  // Instance field (not const) so tests can disable it and exercise the real
  // sign-in path against mocked Firebase/Google dependencies.
  final bool debugBypassAuth;

  AuthProvider({
    FirebaseAuth? auth,
    GoogleSignIn? googleSignIn,
    ApiService? api,
    // Bypass only in debug builds: release gets real Firebase auth (working
    // sign-in/sign-out). Tests pass the flag explicitly when needed.
    bool? bypassAuth,
  })  : debugBypassAuth = bypassAuth ?? kDebugMode,
        _auth = auth ?? FirebaseAuth.instance,
        _googleSignIn = googleSignIn ?? GoogleSignIn(),
        _api = api ?? ApiService() {
    _loadCachedPermissions();
    _auth.authStateChanges().listen((u) async {
      if (u != null) await _refreshPermissions();
      notifyListeners();
    });
  }

  User? get user => _auth.currentUser;
  bool get isSignedIn => debugBypassAuth || user != null;
  bool _loading = false;
  bool get loading => _loading;

  bool get isAdmin => debugBypassAuth || user?.email == 'lx.mw001@gmail.com';

  // Cached permissions from token claims
  Set<String> _permissions = {};
  bool hasPermission(String permission) => _permissions.contains(permission);
  bool get canDownload => debugBypassAuth || hasPermission('offline_play');
  bool get hasSuggestedPlaylists =>
      debugBypassAuth || hasPermission('suggest_playlists');

  Future<void> _loadCachedPermissions() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getStringList(_permsCacheKey);
    if (cached != null && cached.isNotEmpty) {
      _permissions = cached.toSet();
      notifyListeners();
    }
  }

  static const _permsCacheKey = 'cached_permissions';

  Future<void> _refreshPermissions() async {
    // Load from cache first so permissions are available immediately
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getStringList(_permsCacheKey);
    if (cached != null) {
      _permissions = cached.toSet();
      notifyListeners();
    }
    // Then try to refresh from server
    try {
      final result = await user?.getIdTokenResult(true);
      final perms = result?.claims?['permissions'] as List<dynamic>? ?? [];
      _permissions = perms.map((e) => e.toString()).toSet();
      await prefs.setStringList(_permsCacheKey, _permissions.toList());
      rlog('[Auth] permissions refreshed: $_permissions');
      notifyListeners();
    } catch (e) {
      rlog('[Auth] using cached permissions: $_permissions');
    }
  }

  Future<bool> signInWithGoogle() async {
    // TEMP DEBUG BYPASS: pretend sign-in succeeded without touching Firebase.
    if (debugBypassAuth) {
      rlog('[Auth] DEBUG BYPASS: signInWithGoogle short-circuited');
      notifyListeners();
      return true;
    }
    try {
      _loading = true;
      notifyListeners();
      final googleUser = await _googleSignIn.signIn();
      if (googleUser == null) return false;
      final googleAuth = await googleUser.authentication;
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      await _auth.signInWithCredential(credential);
      await _refreshPermissions();
      return true;
    } catch (e) {
      rlog('[Auth] signInWithGoogle error: $e');
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    // TEMP DEBUG BYPASS: keep the fake signed-in state; just clear perms cache.
    if (debugBypassAuth) {
      rlog('[Auth] DEBUG BYPASS: signOut ignored');
      return;
    }
    await _googleSignIn.signOut();
    await _auth.signOut();
    _permissions = {};
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_permsCacheKey);
    notifyListeners();
  }

  Future<String?> getIdToken() async => user?.getIdToken();

  /// Sync a liked song to the server (fire-and-forget, local state is source of truth)
  void syncLike(String serverId, bool liked) {
    if (!isSignedIn || serverId.isEmpty) return;
    if (liked) {
      _api.post('/users/me/liked-songs/$serverId').catchError((e) {
        rlog('[Auth] syncLike error: $e');
        return null;
      });
    } else {
      _api.delete('/users/me/liked-songs/$serverId').catchError((e) {
        rlog('[Auth] syncUnlike error: $e');
      });
    }
  }

  /// Sync a downloaded song to the server (fire-and-forget)
  void syncDownload(String serverId, bool downloaded) {
    if (!isSignedIn || serverId.isEmpty) return;
    if (downloaded) {
      _api.post('/users/me/downloads/$serverId').catchError((e) {
        rlog('[Auth] syncDownload error: $e');
        return null;
      });
    } else {
      _api.delete('/users/me/downloads/$serverId').catchError((e) {
        rlog('[Auth] syncDeleteDownload error: $e');
      });
    }
  }
}
