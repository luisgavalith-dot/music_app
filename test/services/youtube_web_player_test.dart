import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:music_app/services/youtube_web_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.lxmw.musicapp/youtube_surface');

  Future<void> emitWebEvent(String json) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      channel.name,
      const StandardMethodCodec()
          .encodeMethodCall(MethodCall('onEvent', json)),
      (_) {},
    );
  }

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    await YouTubeWebPlayer.instance.ensureReady();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('load() clears the previous video position and duration', () async {
    await emitWebEvent(
      '{"type":"timeUpdate","data":{"position":205.5,"duration":240}}',
    );
    expect(YouTubeWebPlayer.instance.position.inMilliseconds, 205500);
    expect(YouTubeWebPlayer.instance.duration.inSeconds, 240);

    await YouTubeWebPlayer.instance.load('nextVideoId');

    expect(YouTubeWebPlayer.instance.position, Duration.zero);
    expect(YouTubeWebPlayer.instance.duration, Duration.zero);
  });

  test('crossfadeTo() clears the previous video position and duration',
      () async {
    await emitWebEvent(
      '{"type":"timeUpdate","data":{"position":199,"duration":223}}',
    );
    expect(YouTubeWebPlayer.instance.position.inSeconds, 199);

    await YouTubeWebPlayer.instance.crossfadeTo('nextVideoId');

    expect(YouTubeWebPlayer.instance.position, Duration.zero);
    expect(YouTubeWebPlayer.instance.duration, Duration.zero);
  });

  test('a fresh timeUpdate after load sets the new progress', () async {
    await emitWebEvent(
      '{"type":"timeUpdate","data":{"position":205,"duration":240}}',
    );
    await YouTubeWebPlayer.instance.load('nextVideoId');
    await emitWebEvent(
      '{"type":"timeUpdate","data":{"position":1.5,"duration":180}}',
    );

    expect(YouTubeWebPlayer.instance.position.inMilliseconds, 1500);
    expect(YouTubeWebPlayer.instance.duration.inSeconds, 180);
  });
}
