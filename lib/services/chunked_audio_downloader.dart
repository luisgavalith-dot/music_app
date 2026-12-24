import 'dart:async';

import 'package:flutter/services.dart';

/// Transfers a resolved audio URL to a local file using parallel range
/// requests. [download] returns the total number of bytes written.
abstract class ChunkedAudioDownloader {
  Future<int> download({
    required String id,
    required String url,
    required String filePath,
    void Function(int received, int total)? onProgress,
  });

  Future<void> cancel(String id);
}

/// Android implementation backed by the native OkHttp range downloader.
///
/// Splits the file into 1 MiB chunks fetched by 4 concurrent HTTP requests
/// (HTTP/2 capable via OkHttp) and writes each chunk at its offset, matching
/// OfflineTune's downloader. This is considerably faster than a single
/// HTTP/1.1 Dart `http` stream.
class MethodChannelChunkedAudioDownloader implements ChunkedAudioDownloader {
  static const MethodChannel _channel =
      MethodChannel('com.lxmw.musicapp/audio_download');

  final Map<String, void Function(int received, int total)> _listeners = {};
  bool _handlerInstalled = false;

  void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'downloadProgress') {
        final args = call.arguments;
        if (args is Map) {
          final id = args['id']?.toString();
          final listener = id == null ? null : _listeners[id];
          if (listener != null) {
            final received = (args['received'] as num?)?.toInt() ?? 0;
            final total = (args['total'] as num?)?.toInt() ?? 0;
            listener(received, total);
          }
        }
      }
      return null;
    });
  }

  @override
  Future<int> download({
    required String id,
    required String url,
    required String filePath,
    void Function(int received, int total)? onProgress,
  }) async {
    _ensureHandler();
    _listeners[id] = onProgress ?? (_, __) {};
    try {
      final result = await _channel.invokeMethod<dynamic>('downloadAudio', {
        'id': id,
        'url': url,
        'path': filePath,
      });
      final total = result is num ? result.toInt() : 0;
      if (total <= 0) {
        throw PlatformException(
          code: 'INVALID_RESPONSE',
          message: 'Native downloader returned no byte count',
        );
      }
      return total;
    } finally {
      _listeners.remove(id);
    }
  }

  @override
  Future<void> cancel(String id) async {
    try {
      await _channel.invokeMethod<void>('cancelAudioDownload', {'id': id});
    } on MissingPluginException {
      // Native side is unavailable (e.g. non-Android host): nothing to cancel.
    } on PlatformException {
      // Best effort: the transfer may already have finished.
    }
  }
}
