import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/music_models.dart';

/// Local storage and metadata for completed downloads.
///
/// Network transfers are owned by `DownloadManager`. This service keeps the
/// existing `downloaded_songs` metadata format and file layout so already
/// downloaded songs continue to play after upgrading.
class DownloadService {
  static const _metaKey = 'downloaded_songs';

  Future<void> _metaQueue = Future<void>.value();

  Future<T> _withMetaLock<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _metaQueue = _metaQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<String?> getDownloadedPath(Song song) =>
      getDownloadedPathById(song.id);

  Future<String?> getDownloadedPathById(String videoId) {
    return _withMetaLock(() async {
      final list = await _readMetaList();
      final entry = list.cast<Map<String, dynamic>?>().firstWhere(
            (e) => e!['id'] == videoId,
            orElse: () => null,
          );
      if (entry == null) return null;
      final path = entry['audioUrl'] as String?;
      if (path == null) return null;
      final file = File(path);
      if (!await file.exists() || await file.length() < 1024) {
        list.removeWhere((e) => e['id'] == videoId);
        await _writeMetaList(list);
        return null;
      }
      return path;
    });
  }

  Future<List<Song>> getDownloadedSongs() {
    return _withMetaLock(() async {
      final list = await _readMetaList();
      return list
          .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    });
  }

  /// Persists a completed download. Must only be called after the final file
  /// has been atomically moved into place.
  Future<void> saveDownloadedMeta(Song song, String localPath) {
    return _withMetaLock(() async {
      final list = await _readMetaList();
      list.removeWhere((e) => e['id'] == song.id);
      final songJson = song.toJson();
      songJson['audioUrl'] = localPath;
      list.insert(0, songJson);
      await _writeMetaList(list);
    });
  }

  Future<void> removeDownloadedMeta(String songId) {
    return _withMetaLock(() async {
      final list = await _readMetaList();
      list.removeWhere((e) => e['id'] == songId);
      await _writeMetaList(list);
    });
  }

  /// Deletes the final and partial files for [song] and removes its metadata.
  Future<void> deleteDownload(Song song) async {
    final finalFile = await getDownloadFile(song);
    final partFile = await getPartialFile(song);
    if (await finalFile.exists()) await finalFile.delete();
    if (await partFile.exists()) await partFile.delete();
    await removeDownloadedMeta(song.id);
  }

  Future<File> getDownloadFile(Song song) async {
    final dir = await getApplicationDocumentsDirectory();
    final safeId = song.id.replaceAll(RegExp(r'[^\w]'), '_');
    final file = File('${dir.path}/downloads/$safeId.mp4');
    await file.parent.create(recursive: true);
    return file;
  }

  Future<File> getPartialFile(Song song) async {
    final finalFile = await getDownloadFile(song);
    return File('${finalFile.path}.part');
  }

  Future<List<Map<String, dynamic>>> _readMetaList() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_metaKey);
    if (raw == null) return [];
    try {
      return List<Map<String, dynamic>>.from(jsonDecode(raw));
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeMetaList(List<Map<String, dynamic>> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_metaKey, jsonEncode(list));
  }
}
