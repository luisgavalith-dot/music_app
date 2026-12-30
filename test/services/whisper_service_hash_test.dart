import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/services/whisper_service.dart';

void main() {
  test('sha256OfFile hashes file contents on a background isolate', () async {
    final dir = await Directory.systemTemp.createTemp('whisper_hash_test');
    addTearDown(() => dir.delete(recursive: true));

    final file = File('${dir.path}/data.bin');
    await file.writeAsBytes(List<int>.generate(1024, (i) => i % 256));

    final digest = await WhisperService.sha256OfFile(file.path);
    expect(
      digest,
      '785b0751fc2c53dc14a4ce3d800e69ef9ce1009eb327ccf458afe09c242c26c9',
    );
  });
}
