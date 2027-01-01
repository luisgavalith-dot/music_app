import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:music_app/services/audio_decoder_service.dart';
import 'package:path_provider/path_provider.dart';

/// Exercises the platform audio decoder (MediaCodec) on a real device:
/// a downloaded .mp4 (AAC in MP4) must decode to raw s16le PCM without error,
/// producing a non-trivial amount of data.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('decodes a downloaded mp4 to raw PCM', (tester) async {
    // Use one of the songs already downloaded on this device.
    final docs = await getApplicationDocumentsDirectory();
    final downloads = Directory('${docs.path}/downloads');
    final files = downloads
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.mp4'))
        .toList();
    expect(files, isNotEmpty,
        reason: 'no downloaded songs on device to test with');

    final input = files.first;
    final output =
        File('${downloads.parent.path}/whisper_cache/test_decode.pcm');

    final info = await AudioDecoderService().decodeToPcm(
      inputPath: input.path,
      outputPath: output.path,
    );

    expect(await output.exists(), isTrue);
    final len = await output.length();
    expect(len, greaterThan(100000), reason: 'decoded PCM suspiciously small');
    // 44.1kHz stereo s16le = 4 bytes/frame; 3-min song ≈ 30 MB. Sanity range:
    expect(len, lessThan(200 * 1024 * 1024));
    expect(info.sampleRate, greaterThan(0));
    expect(info.channels, inInclusiveRange(1, 2));

    await output.delete();
  });
}
