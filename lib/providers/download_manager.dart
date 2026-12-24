import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/music_models.dart';
import '../services/audio_stream_resolver.dart';
import '../services/chunked_audio_downloader.dart';
import '../services/download_service.dart';
import '../utils/logger.dart';

enum DownloadStatus {
  queued,
  resolving,
  downloading,
  completed,
  failed,
  cancelled
}

/// Target audio quality for downloads. Higher quality = bigger files and
/// longer download times.
enum DownloadQuality {
  /// Highest available bitrate (~128-256 kbps, ~3-8 MB per song).
  high(0),

  /// ~96 kbps cap (~2-3 MB per song).
  medium(96),

  /// ~50 kbps cap (~1-2 MB per song).
  low(50);

  const DownloadQuality(this.maxBitrateKbps);

  /// Bitrate cap in kbps passed to the native resolver. 0 = no cap.
  final int maxBitrateKbps;

  static DownloadQuality fromName(String? name) =>
      DownloadQuality.values.firstWhere(
        (q) => q.name == name,
        orElse: () => DownloadQuality.high,
      );
}

typedef DownloadSyncCallback = void Function(Song song, bool downloaded);

class DownloadTask {
  final Song song;
  DownloadStatus status;
  int received;
  int total;
  String? error;

  DownloadTask({
    required this.song,
    required this.status,
    this.received = 0,
    this.total = 0,
    this.error,
  });

  bool get isActive =>
      status == DownloadStatus.resolving ||
      status == DownloadStatus.downloading;
  bool get isQueued => status == DownloadStatus.queued;

  double? get progress =>
      total > 0 ? (received / total).clamp(0.0, 1.0).toDouble() : null;

  Map<String, dynamic> toJson() => {
        'song': song.toJson(),
        'status': status.name,
        'received': received,
        'total': total,
        'error': error,
      };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final statusName = json['status']?.toString() ?? 'queued';
    return DownloadTask(
      song: Song.fromJson(Map<String, dynamic>.from(json['song'] as Map)),
      status: DownloadStatus.values.firstWhere(
        (s) => s.name == statusName,
        orElse: () => DownloadStatus.queued,
      ),
      received: (json['received'] as num?)?.toInt() ?? 0,
      total: (json['total'] as num?)?.toInt() ?? 0,
      error: json['error']?.toString(),
    );
  }
}

class _CancelledDownload implements Exception {
  const _CancelledDownload();
}

class _RetryableDownload implements Exception {
  final String message;
  const _RetryableDownload(this.message);
}

/// Owns the download queue, concurrency, retries, resume, and persistence.
class DownloadManager extends ChangeNotifier {
  static const _tasksKey = 'download_tasks_v1';
  static const _qualityKey = 'download_quality_v1';

  final AudioStreamResolver _resolver;
  final ChunkedAudioDownloader? _chunkedDownloader;
  final DownloadService _storage;
  final http.Client Function() _clientFactory;
  final int maxConcurrent;
  final Duration retryDelay;

  DownloadSyncCallback? onSync;
  final Map<String, DownloadTask> _tasks = {};
  final Set<String> _downloadedIds = {};
  final Map<String, http.Client> _activeClients = {};
  final Set<String> _cancelRequested = {};

  bool _initialized = false;
  int _activeCount = 0;
  Future<void>? _initFuture;
  Future<void> _persistChain = Future<void>.value();
  Timer? _notifyTimer;
  bool _disposed = false;

  DownloadQuality _quality = DownloadQuality.high;
  DownloadQuality get quality => _quality;

  /// Exposes the storage service so widgets can look up downloaded file paths.
  DownloadService get storage => _storage;

  Future<void> setQuality(DownloadQuality quality) async {
    if (quality == _quality) return;
    _quality = quality;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_qualityKey, quality.name);
  }

  DownloadManager({
    AudioStreamResolver? resolver,
    ChunkedAudioDownloader? chunkedDownloader,
    DownloadService? storage,
    http.Client Function()? clientFactory,
    DownloadSyncCallback? syncCallback,
    this.maxConcurrent = 3,
    this.retryDelay = const Duration(milliseconds: 500),
  })  : _resolver = resolver ?? AndroidAudioStreamResolver(),
        _chunkedDownloader = chunkedDownloader,
        _storage = storage ?? DownloadService(),
        _clientFactory = clientFactory ?? http.Client.new,
        onSync = syncCallback;

  Future<void> init() => _initFuture ??= _initialize();

  Future<void> _initialize() async {
    final downloaded = await _storage.getDownloadedSongs();
    for (final song in downloaded) {
      if (await _storage.getDownloadedPathById(song.id) != null) {
        _downloadedIds.add(song.id);
      }
    }

    final prefs = await SharedPreferences.getInstance();
    _quality = DownloadQuality.fromName(prefs.getString(_qualityKey));
    final raw = prefs.getString(_tasksKey);
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;
        for (final entry in list) {
          final task = DownloadTask.fromJson(
            Map<String, dynamic>.from(entry as Map),
          );
          final id = task.song.id;
          if (id.isEmpty) continue;
          if (_downloadedIds.contains(id)) {
            task.status = DownloadStatus.completed;
          } else if (task.status == DownloadStatus.completed ||
              task.status == DownloadStatus.resolving ||
              task.status == DownloadStatus.downloading) {
            task.status = DownloadStatus.queued;
            task.error = null;
          }
          _tasks[id] = task;
        }
      } catch (e) {
        rlog('[DownloadManager] Could not restore tasks: $e');
      }
    }

    _initialized = true;
    await _persistTasks();
    _schedule();
  }

  List<DownloadTask> get tasks => List.unmodifiable(_tasks.values);
  List<DownloadTask> get activeTasks => _tasks.values
      .where((t) =>
          t.status != DownloadStatus.completed &&
          t.status != DownloadStatus.cancelled)
      .toList(growable: false);
  List<DownloadTask> get failedTasks => _tasks.values
      .where((t) => t.status == DownloadStatus.failed)
      .toList(growable: false);

  DownloadStatus? statusFor(String songId) =>
      _tasks[songId]?.status ??
      (_downloadedIds.contains(songId) ? DownloadStatus.completed : null);

  DownloadTask? taskFor(String songId) => _tasks[songId];
  bool isDownloaded(String songId) => _downloadedIds.contains(songId);

  Future<void> enqueue(Song song) async {
    await init();
    await _enqueue(song);
  }

  Future<void> enqueueAll(Iterable<Song> songs) async {
    await init();
    for (final song in songs) {
      await _enqueue(song);
    }
  }

  Future<void> _enqueue(Song song) async {
    if (_downloadedIds.contains(song.id)) {
      if (await _storage.getDownloadedPathById(song.id) != null) return;
      _downloadedIds.remove(song.id);
    }

    final existing = _tasks[song.id];
    if (existing != null) {
      if (existing.isActive ||
          existing.isQueued ||
          existing.status == DownloadStatus.completed) {
        return;
      }
      existing.status = DownloadStatus.queued;
      existing.error = null;
      existing.received = 0;
      existing.total = 0;
    } else {
      _tasks[song.id] = DownloadTask(song: song, status: DownloadStatus.queued);
    }
    _cancelRequested.remove(song.id);
    _notifyNow();
    unawaited(_persistTasks());
    _schedule();
  }

  void _schedule() {
    if (!_initialized || _disposed) return;
    while (_activeCount < maxConcurrent) {
      DownloadTask? next;
      for (final task in _tasks.values) {
        if (task.status == DownloadStatus.queued &&
            !_cancelRequested.contains(task.song.id)) {
          next = task;
          break;
        }
      }
      if (next == null) break;
      final id = next.song.id;
      next.status = DownloadStatus.resolving;
      _activeCount++;
      _notifyNow();
      unawaited(_runTask(id).whenComplete(() {
        _activeCount--;
        _schedule();
      }));
    }
  }

  Future<void> _runTask(String id) async {
    final task = _tasks[id];
    if (task == null) return;
    final song = task.song;
    String? lastError;

    for (var attempt = 0; attempt < 3; attempt++) {
      if (_cancelRequested.contains(id)) {
        await _markCancelled(task);
        return;
      }

      task.status = DownloadStatus.resolving;
      task.error = null;
      _notifyNow();

      ResolvedAudioStream stream;
      try {
        stream = await _resolver.resolve(
          song.id,
          maxBitrateKbps: _quality.maxBitrateKbps,
        );
      } catch (e) {
        lastError = e.toString();
        if (e is AudioStreamResolutionException &&
            (e.code == 'INVALID_ARGUMENT' ||
                e.code == 'NO_AUDIO_STREAM' ||
                e.code == 'UNSUPPORTED_PLATFORM')) {
          break;
        }
        if (attempt < 2) {
          await Future<void>.delayed(retryDelay * (attempt + 1));
        }
        continue;
      }

      if (_cancelRequested.contains(id)) {
        await _markCancelled(task);
        return;
      }

      try {
        if (stream.isExpired) {
          throw const _RetryableDownload('Audio stream URL expired');
        }
        await _downloadStream(task, stream);
        return;
      } on _CancelledDownload {
        await _markCancelled(task);
        return;
      } on _RetryableDownload catch (e) {
        lastError = e.message;
      } catch (e) {
        lastError = e.toString();
        rlog('[DownloadManager] Transfer failed for ${song.id}: $e');
      }

      if (_cancelRequested.contains(id)) {
        await _markCancelled(task);
        return;
      }
      if (attempt < 2) {
        await Future<void>.delayed(retryDelay * (attempt + 1));
      }
    }

    if (_cancelRequested.contains(id)) {
      await _markCancelled(task);
      return;
    }
    task.status = DownloadStatus.failed;
    task.error = lastError ?? 'Download failed';
    _notifyNow();
    await _persistTasks();
  }

  Future<void> _downloadStream(
      DownloadTask task, ResolvedAudioStream stream) async {
    final nativeDownloader = _chunkedDownloader;
    if (nativeDownloader != null) {
      await _downloadStreamChunked(task, stream, nativeDownloader);
    } else {
      await _downloadStreamDart(task, stream);
    }
  }

  /// Native Android transfer: 1 MiB ranges, 4 parallel requests, OkHttp.
  Future<void> _downloadStreamChunked(
    DownloadTask task,
    ResolvedAudioStream stream,
    ChunkedAudioDownloader downloader,
  ) async {
    final id = task.song.id;
    final song = task.song;
    final partFile = await _storage.getPartialFile(song);

    // Chunked transfers write ranges at random offsets, so a partial file
    // cannot be resumed by its length. Always start a fresh transfer.
    if (await partFile.exists()) {
      await partFile.delete();
    }

    task.status = DownloadStatus.downloading;
    task.received = 0;
    task.total = 0;
    task.error = null;
    _notifyNow();

    int total;
    try {
      total = await downloader.download(
        id: id,
        url: stream.url,
        filePath: partFile.path,
        onProgress: (received, totalBytes) {
          if (_cancelRequested.contains(id)) return;
          task.received = received;
          if (totalBytes > 0) task.total = totalBytes;
          _notifyProgress();
        },
      );
    } on PlatformException catch (e) {
      if (e.code == 'CANCELLED') {
        throw const _CancelledDownload();
      }
      if (e.code == 'RANGE_UNSUPPORTED') {
        // Server ignored Range requests: fall back to a plain Dart download.
        await _downloadStreamDart(task, stream);
        return;
      }
      throw _RetryableDownload('${e.code}: ${e.message ?? e.code}');
    } on MissingPluginException {
      await _downloadStreamDart(task, stream);
      return;
    } catch (e) {
      if (_cancelRequested.contains(id)) throw const _CancelledDownload();
      rethrow;
    }

    if (_cancelRequested.contains(id)) throw const _CancelledDownload();
    if (total < 1024) {
      throw const _RetryableDownload('Downloaded file was too small');
    }
    if (!await partFile.exists()) {
      throw const _RetryableDownload('Downloaded file was missing');
    }
    final actual = await partFile.length();
    if (actual != total) {
      throw _RetryableDownload('Incomplete download ($actual of $total bytes)');
    }

    final finalFile = await _storage.getDownloadFile(song);
    if (await finalFile.exists()) await finalFile.delete();
    await partFile.rename(finalFile.path);
    await _storage.saveDownloadedMeta(song, finalFile.path);
    _downloadedIds.add(id);

    task.status = DownloadStatus.completed;
    task.received = total;
    task.total = total;
    task.error = null;
    _notifyNow();
    await _persistTasks();
    try {
      onSync?.call(song, true);
    } catch (e) {
      rlog('[DownloadManager] sync callback failed: $e');
    }
  }

  /// Single-stream Dart transfer (used on non-Android and as fallback).
  Future<void> _downloadStreamDart(
      DownloadTask task, ResolvedAudioStream stream) async {
    final id = task.song.id;
    final song = task.song;
    final partFile = await _storage.getPartialFile(song);
    final existingBytes = await partFile.exists() ? await partFile.length() : 0;

    final client = _clientFactory();
    _activeClients[id] = client;
    try {
      final request = http.Request('GET', Uri.parse(stream.url));
      request.headers['Accept-Encoding'] = 'identity';
      if (existingBytes > 0) {
        request.headers['Range'] = 'bytes=$existingBytes-';
      }

      final response = await client.send(request).timeout(
            const Duration(seconds: 45),
          );
      if (response.statusCode == 416) {
        await response.stream.drain<void>();
        if (existingBytes > 0 && await partFile.exists()) {
          await partFile.delete();
        }
        throw const _RetryableDownload('Range request was not satisfiable');
      }
      if (response.statusCode != 200 && response.statusCode != 206) {
        await response.stream.drain<void>();
        throw _RetryableDownload('HTTP ${response.statusCode}');
      }

      final append = response.statusCode == 206 && existingBytes > 0;
      final offset = append ? existingBytes : 0;
      final total = _responseTotal(response, offset, append);
      task.status = DownloadStatus.downloading;
      task.received = offset;
      task.total = total ?? 0;
      task.error = null;
      _notifyNow();

      final sink = partFile.openWrite(
        mode: append ? FileMode.append : FileMode.write,
      );
      var sinkClosed = false;
      var received = offset;
      try {
        await for (final chunk
            in response.stream.timeout(const Duration(seconds: 45))) {
          if (_cancelRequested.contains(id)) {
            throw const _CancelledDownload();
          }
          sink.add(chunk);
          received += chunk.length;
          task.received = received;
          if (total != null && total > 0) task.total = total;
          _notifyProgress();
        }
        await sink.flush();
        await sink.close();
        sinkClosed = true;
      } finally {
        if (!sinkClosed) {
          await sink.close().catchError((_) {});
        }
      }

      if (_cancelRequested.contains(id)) {
        throw const _CancelledDownload();
      }
      if (total != null && total > 0 && received != total) {
        throw _RetryableDownload(
            'Incomplete download ($received of $total bytes)');
      }
      if (received < 1024) {
        throw const _RetryableDownload('Downloaded file was too small');
      }

      final finalFile = await _storage.getDownloadFile(song);
      if (await finalFile.exists()) await finalFile.delete();
      await partFile.rename(finalFile.path);
      await _storage.saveDownloadedMeta(song, finalFile.path);
      _downloadedIds.add(id);

      task.status = DownloadStatus.completed;
      task.received = received;
      task.total = received;
      task.error = null;
      _notifyNow();
      await _persistTasks();
      try {
        onSync?.call(song, true);
      } catch (e) {
        rlog('[DownloadManager] sync callback failed: $e');
      }
    } finally {
      final activeClient = _activeClients.remove(id);
      (activeClient ?? client).close();
    }
  }

  int? _responseTotal(http.StreamedResponse response, int offset, bool append) {
    final range = response.headers['content-range'];
    if (range != null) {
      final match = RegExp(r'bytes \d+-\d+/(\d+)').firstMatch(range);
      if (match != null) return int.tryParse(match.group(1)!);
    }
    final length = response.contentLength;
    if (length == null || length <= 0) return null;
    return (append ? offset : 0) + length;
  }

  Future<void> cancel(String songId) async {
    await init();
    final task = _tasks[songId];
    if (task == null || task.status == DownloadStatus.completed) return;
    _cancelRequested.add(songId);

    if (task.status == DownloadStatus.queued ||
        task.status == DownloadStatus.failed ||
        task.status == DownloadStatus.cancelled) {
      task.status = DownloadStatus.cancelled;
      task.error = null;
      _cancelRequested.remove(songId);
      _notifyNow();
      await _persistTasks();
      return;
    }

    _activeClients[songId]?.close();
    await _chunkedDownloader?.cancel(songId);
  }

  Future<void> cancelAll() async {
    await init();
    for (final task in _tasks.values.toList(growable: false)) {
      if (task.status == DownloadStatus.queued ||
          task.status == DownloadStatus.resolving ||
          task.status == DownloadStatus.downloading) {
        await cancel(task.song.id);
      }
    }
  }

  Future<void> _markCancelled(DownloadTask task) async {
    _cancelRequested.remove(task.song.id);
    _activeClients.remove(task.song.id)?.close();
    task.status = DownloadStatus.cancelled;
    task.error = null;
    final partFile = await _storage.getPartialFile(task.song);
    try {
      if (await partFile.exists()) await partFile.delete();
    } on FileSystemException {
      // Cleanup is best-effort if a previous cancellation path removed it.
    }
    _notifyNow();
    await _persistTasks();
  }

  Future<void> retry(String songId) async {
    await init();
    final task = _tasks[songId];
    if (task == null) return;
    if (task.status != DownloadStatus.failed &&
        task.status != DownloadStatus.cancelled) {
      return;
    }
    _cancelRequested.remove(songId);
    task.status = DownloadStatus.queued;
    task.error = null;
    task.received = 0;
    task.total = 0;
    _notifyNow();
    await _persistTasks();
    _schedule();
  }

  Future<void> retryFailed() async {
    await init();
    for (final task in failedTasks) {
      await retry(task.song.id);
    }
  }

  Future<void> delete(Song song) async {
    await init();
    final task = _tasks[song.id];
    final wasDownloaded = _downloadedIds.contains(song.id) ||
        task?.status == DownloadStatus.completed;
    if (task != null &&
        (task.isActive ||
            task.status == DownloadStatus.queued ||
            task.status == DownloadStatus.cancelled)) {
      await cancel(song.id);
    }
    _tasks.remove(song.id);
    _downloadedIds.remove(song.id);
    _cancelRequested.remove(song.id);
    await _storage.deleteDownload(song);
    _notifyNow();
    await _persistTasks();
    if (wasDownloaded) {
      try {
        onSync?.call(song, false);
      } catch (e) {
        rlog('[DownloadManager] sync callback failed: $e');
      }
    }
  }

  Future<void> _persistTasks() {
    final snapshot = _tasks.values.map((t) => t.toJson()).toList();
    _persistChain = _persistChain.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tasksKey, jsonEncode(snapshot));
    }).catchError((e) {
      rlog('[DownloadManager] Could not persist tasks: $e');
    });
    return _persistChain;
  }

  void _notifyProgress() {
    if (_disposed) return;
    _notifyTimer ??= Timer(const Duration(milliseconds: 200), () {
      _notifyTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  void _notifyNow() {
    if (_disposed) return;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _notifyTimer?.cancel();
    for (final client in _activeClients.values) {
      client.close();
    }
    _activeClients.clear();
    super.dispose();
  }
}
