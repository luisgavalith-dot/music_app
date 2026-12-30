import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

/// A network image with memory + disk caching so covers render offline
/// once they have been viewed online at least once.
///
/// Use [CachedThumb] as a drop-in replacement for `Image.network` and
/// [CachedThumb.provider] where an `ImageProvider` is needed (e.g.
/// `CircleAvatar.backgroundImage`).
class CachedThumb extends StatelessWidget {
  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? fallback;

  const CachedThumb({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.fallback,
  });

  /// Disk-cached [ImageProvider] equivalent of `NetworkImage`.
  static ImageProvider provider(String imageUrl) =>
      CachedNetworkImageProvider(imageUrl);

  Widget _fallbackBox(Widget? fallback) {
    return fallback ??
        Container(
          color: Colors.grey[850],
          child: const Icon(Icons.music_note, color: Colors.white24),
        );
  }

  @override
  Widget build(BuildContext context) {
    if (imageUrl.isEmpty) {
      return SizedBox(
        width: width,
        height: height,
        child: Center(child: _fallbackBox(fallback)),
      );
    }
    return CachedNetworkImage(
      imageUrl: imageUrl,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: 512,
      placeholder: (_, __) => Container(
        width: width,
        height: height,
        color: Colors.grey[850],
      ),
      errorWidget: (_, __, ___) => SizedBox(
        width: width,
        height: height,
        child: Center(child: _fallbackBox(fallback)),
      ),
    );
  }
}
