import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../models/music_models.dart';

/// Pre-downloads song cover images into the shared disk cache
/// (DefaultCacheManager, the same cache [CachedThumb] reads from) so
/// covers render offline even if the user never scrolled past them
/// while online.
class ThumbCacheService {
  ThumbCacheService._();

  static final ThumbCacheService instance = ThumbCacheService._();

  static const int _maxBatch = 60;
  final Set<String> _warmed = {};

  /// Fire-and-forget warm-up for a list of songs. Skips URLs already
  /// requested this session. Safe to call from anywhere.
  void warm(List<Song> songs) {
    var queued = 0;
    for (final song in songs) {
      final url = song.imageUrl;
      if (url.isEmpty || _warmed.contains(url)) continue;
      if (_warmed.length >= _maxBatch) break;
      _warmed.add(url);
      queued++;
      unawaited(
        DefaultCacheManager().downloadFile(url).then(
          (_) {},
          onError: (Object e) {
            developer.log('thumb warm failed: $e', name: 'ThumbCacheService');
            _warmed.remove(url); // allow retry on next call
          },
        ),
      );
    }
    if (queued > 0) {
      developer.log('warming $queued thumbnails', name: 'ThumbCacheService');
    }
  }
}
