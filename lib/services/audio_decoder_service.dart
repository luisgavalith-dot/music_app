import 'dart:io';

import 'package:flutter/services.dart';

import '../utils/logger.dart';

/// Decodes compressed audio (.mp4/.m4a AAC, MP3, …) to raw s16le PCM via the
/// platform decoder (MediaCodec on Android). Whisper needs PCM samples, but the
/// app stores downloads as .mp4 and cached streams as .m4a.
class AudioDecoderService {
  static const _channel = MethodChannel('com.lxmw.musicapp/audio_decoder');

  /// Decodes [inputPath] to raw s16le PCM at [outputPath].
  ///
  /// Returns the decoded file's sample rate and channel count. Throws a
  /// [PlatformException] when the platform decoder fails or the file has no
  /// audio track.
  Future<({String path, int sampleRate, int channels})> decodeToPcm({
    required String inputPath,
    required String outputPath,
  }) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'decodeToPcm',
      {'input': inputPath, 'output': outputPath},
    );
    if (result == null) {
      throw const FileSystemException('Audio decode returned no result');
    }
    final path = result['path'] as String?;
    final sampleRate = result['sampleRate'] as int?;
    final channels = result['channels'] as int?;
    if (path == null || sampleRate == null || channels == null) {
      throw const FileSystemException('Audio decode returned incomplete result');
    }
    rlog('[AudioDecoder] decoded $inputPath -> $outputPath '
        '(${sampleRate}Hz, $channels ch)');
    return (path: path, sampleRate: sampleRate, channels: channels);
  }
}
