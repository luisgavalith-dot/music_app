import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/providers/download_manager.dart';
import 'package:music_app/services/audio_stream_resolver.dart';
import 'package:music_app/services/chunked_audio_downloader.dart';
import 'package:music_app/services/download_service.dart';

/// Real-device smoke test for the NewPipeExtractor method channel.
///
/// Requires internet access and an Android device/emulator:
///   flutter test integration_test/audio_resolver_smoke_test.dart -d DEVICE_ID
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('resolves a direct audio stream on the device', (tester) async {
    const channel = MethodChannel('com.lxmw.musicapp/audio_resolver');
    final result = await channel.invokeMethod<Map<dynamic, dynamic>>(
      'resolveAudioStream',
      {'videoId': 'dQw4w9WgXcQ'},
    );

    expect(result, isNotNull);
    expect(result!['url'], isA<String>());
    expect((result['url'] as String).isNotEmpty, isTrue);
    expect(result['mimeType'], startsWith('audio/'));
  });

  testWidgets('downloads and removes a real audio file', (tester) async {
    final song = Song(
      id: 'dQw4w9WgXcQ',
      title: 'Smoke test',
      artist: 'Smoke test',
      album: '',
      imageUrl: '',
      originalName: 'Smoke test',
      audioUrl: '',
      duration: Duration(minutes: 3),
    );
    final manager = DownloadManager(
      resolver: AndroidAudioStreamResolver(),
      chunkedDownloader: MethodChannelChunkedAudioDownloader(),
      maxConcurrent: 1,
      retryDelay: const Duration(milliseconds: 200),
    );
    await manager.init();
    await manager.delete(song);
    await manager.enqueue(song);

    for (var i = 0; i < 1200; i++) {
      final status = manager.statusFor(song.id);
      if (status == DownloadStatus.completed ||
          status == DownloadStatus.failed) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    final task = manager.taskFor(song.id);
    expect(
      task?.status,
      DownloadStatus.completed,
      reason: task?.error,
    );
    expect(manager.isDownloaded(song.id), isTrue);
    final path = await DownloadService().getDownloadedPath(song);
    expect(path, isNotNull);
    expect(await File(path!).length(), greaterThan(1024));

    await manager.delete(song);
    expect(manager.isDownloaded(song.id), isFalse);
  });
}
