import 'package:flutter/services.dart';

class AudioStreamResolutionException implements Exception {
  final String code;
  final String message;

  const AudioStreamResolutionException(this.code, this.message);

  @override
  String toString() => 'AudioStreamResolutionException($code): $message';
}

class ResolvedAudioStream {
  final String url;
  final String mimeType;
  final int bitrate;
  final int itag;
  final DateTime? expiresAt;
  final String? audioLanguage;
  final String? audioTrackName;

  const ResolvedAudioStream({
    required this.url,
    required this.mimeType,
    this.bitrate = 0,
    this.itag = 0,
    this.expiresAt,
    this.audioLanguage,
    this.audioTrackName,
  });

  factory ResolvedAudioStream.fromMap(Map<dynamic, dynamic> map) {
    final rawExpires = map['expiresAt'];
    final expiresMs = rawExpires is num ? rawExpires.toInt() : null;
    return ResolvedAudioStream(
      url: map['url']?.toString() ?? '',
      mimeType: map['mimeType']?.toString() ?? 'audio/mp4',
      bitrate: (map['bitrate'] as num?)?.toInt() ?? 0,
      itag: (map['itag'] as num?)?.toInt() ?? 0,
      expiresAt: expiresMs != null
          ? DateTime.fromMillisecondsSinceEpoch(expiresMs, isUtc: true)
          : null,
      audioLanguage: map['audioLanguage']?.toString(),
      audioTrackName: map['audioTrackName']?.toString(),
    );
  }

  bool get isExpired =>
      expiresAt != null && !DateTime.now().toUtc().isBefore(expiresAt!);
}

abstract class AudioStreamResolver {
  Future<ResolvedAudioStream> resolve(String videoId, {int maxBitrateKbps});
}

class AndroidAudioStreamResolver implements AudioStreamResolver {
  static const _defaultChannel =
      MethodChannel('com.lxmw.musicapp/audio_resolver');

  final MethodChannel _channel;

  AndroidAudioStreamResolver({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  @override
  Future<ResolvedAudioStream> resolve(String videoId,
      {int maxBitrateKbps = 0}) async {
    try {
      final result = await _channel.invokeMethod<dynamic>(
        'resolveAudioStream',
        {'videoId': videoId, 'maxBitrateKbps': maxBitrateKbps},
      );
      if (result is! Map) {
        throw const AudioStreamResolutionException(
          'INVALID_RESPONSE',
          'Audio resolver returned no stream',
        );
      }
      final stream = ResolvedAudioStream.fromMap(result);
      if (stream.url.isEmpty) {
        throw const AudioStreamResolutionException(
          'NO_AUDIO_STREAM',
          'Audio resolver returned an empty URL',
        );
      }
      return stream;
    } on PlatformException catch (e) {
      throw AudioStreamResolutionException(
        e.code,
        e.message ?? 'Could not resolve audio stream',
      );
    } on MissingPluginException {
      throw const AudioStreamResolutionException(
        'UNSUPPORTED_PLATFORM',
        'Audio extraction is only available on Android',
      );
    }
  }
}
