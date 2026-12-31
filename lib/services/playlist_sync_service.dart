import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import '../models/music_models.dart';
import '../utils/logger.dart';

/// Two-way sync between the local `saved_playlists` store and the server's
/// `/playlists` API (Firestore-backed, per-user via Firebase auth).
///
/// Design notes:
/// - Local remains the working store; the server is the durable mirror.
/// - Every server call is fire-and-forget from the caller's perspective:
///   failures are logged and swallowed so sync never breaks a user flow.
/// - When there is no signed-in Firebase user (debug bypass), all calls are
///   no-ops — sync stays dormant until real auth exists.
/// - Matching between local and server playlists is by name (the server has
///   no client-side id to correlate with the local timestamp id).
class PlaylistSyncService {
  PlaylistSyncService(
      {ApiService? api, this.enabled = true, User? Function()? currentUser})
      : _api = api ?? ApiService(),
        _currentUser = currentUser;

  final ApiService _api;
  final bool enabled;

  /// Injectable user lookup (defaults to FirebaseAuth.instance) so tests can
  /// run without an initialized Firebase app.
  final User? Function()? _currentUser;

  User? get _user {
    if (_currentUser != null) return _currentUser!();
    try {
      return FirebaseAuth.instance.currentUser;
    } catch (_) {
      // Firebase app not initialized (e.g. unit tests) — sync stays dormant.
      return null;
    }
  }

  /// Local record of which local playlist names have been pushed to the
  /// server, mapped to the server playlist id, so updates/deletes can target
  /// the right server document without a name lookup every time.
  static const _mappingKey = 'playlist_sync_map';

  static const _timeout = Duration(seconds: 10);

  Future<Map<String, String>> _loadMapping() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_mappingKey);
    if (raw == null) return {};
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return {};
  }

  Future<void> _saveMapping(Map<String, String> map) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_mappingKey, jsonEncode(map));
  }

  /// True when a real Firebase user is signed in (sync requires a token).
  bool get _hasUser => _user != null;

  /// Push a locally saved playlist to the server. Creates the server
  /// playlist if it has not been pushed yet, otherwise replaces its songs.
  Future<void> pushPlaylist(String name, List<Song> songs) async {
    if (!enabled || !_hasUser) return;
    try {
      final mapping = await _loadMapping();
      var serverId = mapping[name];

      if (serverId == null) {
        final created = await _api.post('/playlists',
            body: {'name': name}, timeout: _timeout);
        serverId = created['id']?.toString();
        if (serverId == null || serverId.isEmpty) {
          rlog('[PlaylistSync] create returned no id for "$name"');
          return;
        }
        mapping[name] = serverId;
        await _saveMapping(mapping);
      }

      // Fetch current server songs and add the missing ones (addSong is
      // append-only; re-pushing an existing playlist must not duplicate).
      final existing =
          await _api.get('/playlists/$serverId/songs', timeout: _timeout);
      final existingIds = (existing is List)
          ? existing.map((s) => s.toString()).toSet()
          : <String>{};

      for (final song in songs) {
        final songId = song.serverId.isNotEmpty ? song.serverId : song.id;
        if (existingIds.contains(songId)) continue;
        await _api.post('/playlists/$serverId/songs',
            body: {'songId': songId}, timeout: _timeout);
      }
      rlog(
          '[PlaylistSync] pushed "$name" (${songs.length} songs) -> $serverId');
    } on ApiException catch (e) {
      rlog('[PlaylistSync] push "$name" failed: ${e.statusCode} ${e.message}');
    } catch (e) {
      rlog('[PlaylistSync] push "$name" error: $e');
    }
  }

  /// Remove a playlist from the server after local deletion.
  Future<void> deletePlaylist(String name) async {
    if (!enabled || !_hasUser) return;
    try {
      final mapping = await _loadMapping();
      final serverId = mapping.remove(name);
      if (serverId != null) await _saveMapping(mapping);
      if (serverId == null) return; // never pushed — nothing to delete
      await _api.delete('/playlists/$serverId', timeout: _timeout);
      rlog('[PlaylistSync] deleted server playlist "$name" ($serverId)');
    } on ApiException catch (e) {
      rlog(
          '[PlaylistSync] delete "$name" failed: ${e.statusCode} ${e.message}');
    } catch (e) {
      rlog('[PlaylistSync] delete "$name" error: $e');
    }
  }

  /// Pull server playlists and merge into the local store. Returns the
  /// merged playlist list (server playlists not present locally are added;
  /// local playlists always win on name conflicts).
  Future<List<Playlist>> pullAndMerge(
      Future<List<Playlist>> Function() loadLocal,
      Future<void> Function(Playlist playlist) saveLocal) async {
    if (!enabled || !_hasUser) return loadLocal();
    try {
      final serverPlaylists = await _api.get('/playlists', timeout: _timeout);
      if (serverPlaylists is! List) return loadLocal();

      final local = await loadLocal();
      final localNames = local.map((p) => p.name).toSet();
      final merged = List<Playlist>.from(local);

      for (final sp in serverPlaylists) {
        final name = sp['name']?.toString();
        final serverId = sp['id']?.toString();
        if (name == null || name.isEmpty || serverId == null) continue;
        if (localNames.contains(name)) continue; // local wins

        // Fetch the songs for this server playlist.
        final songIds =
            await _api.get('/playlists/$serverId/songs', timeout: _timeout);
        final songs = <Song>[];
        if (songIds is List) {
          for (final songId in songIds) {
            try {
              final data = await _api.get('/songs/$songId', timeout: _timeout);
              songs.add(Song(
                id: data['youtubeId']?.toString() ?? songId.toString(),
                serverId: songId.toString(),
                title: data['title']?.toString() ?? '',
                artist: data['artistName']?.toString() ?? '',
                album: data['album']?.toString() ?? '',
                imageUrl: data['coverImageUrl']?.toString() ?? '',
                originalName: data['videoTitle']?.toString() ??
                    data['title']?.toString() ??
                    '',
                audioUrl: '',
                duration: Duration(
                    seconds: (data['durationSeconds'] as num?)?.toInt() ?? 0),
                genres: (data['genres'] as List?)
                        ?.map((e) => e.toString())
                        .toList() ??
                    const [],
              ));
            } catch (_) {
              // Song missing server-side — skip it, keep the rest.
            }
          }
        }

        final playlist = Playlist(
          id: 'srv-$serverId',
          name: name,
          imageUrl: songs.isNotEmpty ? songs.first.imageUrl : '',
          songs: songs,
        );
        await saveLocal(playlist);
        merged.add(playlist);
        // Record the mapping so future pushes/deletes target this doc.
        final mapping = await _loadMapping();
        mapping[name] = serverId;
        await _saveMapping(mapping);
      }
      if (merged.length > local.length) {
        rlog(
            '[PlaylistSync] pulled ${merged.length - local.length} playlist(s) from server');
      }
      return merged;
    } on ApiException catch (e) {
      rlog('[PlaylistSync] pull failed: ${e.statusCode} ${e.message}');
      return loadLocal();
    } catch (e) {
      rlog('[PlaylistSync] pull error: $e');
      return loadLocal();
    }
  }
}
