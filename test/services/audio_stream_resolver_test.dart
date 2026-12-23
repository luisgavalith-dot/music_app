import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/services/audio_stream_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.lxmw.musicapp/audio_resolver');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('parses the native resolver response', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'resolveAudioStream');
      expect(call.arguments, {'videoId': 'dQw4w9WgXcQ', 'maxBitrateKbps': 0});
      return {
        'url': 'https://example.invalid/audio',
        'mimeType': 'audio/mp4',
        'bitrate': 128000,
        'itag': 140,
        'expiresAt': 1893456000000,
        'audioLanguage': 'es',
        'audioTrackName': 'Spanish',
      };
    });

    final resolver = AndroidAudioStreamResolver(channel: channel);
    final stream = await resolver.resolve('dQw4w9WgXcQ');

    expect(stream.url, 'https://example.invalid/audio');
    expect(stream.mimeType, 'audio/mp4');
    expect(stream.bitrate, 128000);
    expect(stream.itag, 140);
    expect(stream.audioLanguage, 'es');
    expect(stream.audioTrackName, 'Spanish');
    expect(stream.expiresAt?.millisecondsSinceEpoch, 1893456000000);
  });

  test('maps platform errors to AudioStreamResolutionException', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'NO_AUDIO_STREAM',
        message: 'No compatible audio stream found',
      );
    });

    final resolver = AndroidAudioStreamResolver(channel: channel);

    await expectLater(
      resolver.resolve('dQw4w9WgXcQ'),
      throwsA(
        isA<AudioStreamResolutionException>()
            .having((e) => e.code, 'code', 'NO_AUDIO_STREAM'),
      ),
    );
  });

  test('rejects a response without a URL', () async {
    messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
              'url': '',
              'mimeType': 'audio/mp4',
            });

    final resolver = AndroidAudioStreamResolver(channel: channel);

    await expectLater(
      resolver.resolve('dQw4w9WgXcQ'),
      throwsA(
        isA<AudioStreamResolutionException>()
            .having((e) => e.code, 'code', 'NO_AUDIO_STREAM'),
      ),
    );
  });
}
