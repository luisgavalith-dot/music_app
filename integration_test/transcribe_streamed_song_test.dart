import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/api_service.dart';
import 'package:music_app/services/audio_cache_service.dart';
import 'package:music_app/services/download_service.dart';
import 'package:music_app/services/whisper_service.dart';
import 'package:music_app/services/audio_stream_resolver.dart';
import 'package:music_app/services/youtube_service.dart';

/// End-to-end check of the transcription pipeline for a STREAMED song —
/// the exact scenario that used to fail with "Download the song first to
/// transcribe." because WebView playback never writes a local file.
///
/// Flow mirrors what PlayerScreen._transcribeSong now does:
///   1. no download, no cached file for the song
///   2. resolve the real stream URL (YouTubeService.getAudioUrl)
///   3. cache it via AudioCacheService
///   4. run Whisper transcription on the cached file
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('transcribes a streamed (trending) song end-to-end',
      (tester) async {
    final youtube = YouTubeService();
    final downloads = DownloadService();
    final cache = AudioCacheService();

    // The test bypasses main.dart, so load the whisper model explicitly
    // (same URL/sha as main.dart). No-op when it's already on the device.
    final modelReady = await WhisperService.instance.ensureModel(
      modelUrl: '${ApiService.baseUrl}/model/whisper',
      expectedSha256:
          '422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898',
    );
    expect(modelReady, isTrue, reason: 'whisper model not available');

    // "Me at the zoo" — 19 seconds, so whisper finishes quickly on the
    // emulator while still exercising the full resolve->cache->transcribe
    // pipeline on real YouTube audio.
    final song = Song(
      id: 'jNQXAC9IVRw',
      title: 'Me at the zoo',
      artist: 'jawed',
      album: '',
      imageUrl: '',
      originalName: 'Me at the zoo',
      audioUrl: '',
      duration: Duration(seconds: 19),
    );

    // Precondition: nothing local for this song (the failing scenario).
    final downloaded = await downloads.getDownloadedPath(song);
    final cached = await cache.getCachedAudioPath(song.id);
    if (downloaded != null) {
      // Device already has it downloaded — delete so we exercise the
      // resolve-and-cache path.
      await File(downloaded).delete();
    }
    if (cached != null && await File(cached).exists()) {
      await File(cached).delete();
    }

    // Resolve the real stream URL (the fix under test) — same path as
    // PlayerScreen: native resolver first, explode gateway as fallback.
    var url = '';
    try {
      final resolved = await AndroidAudioStreamResolver().resolve(song.id);
      url = resolved.url;
    } catch (_) {}
    if (url.isEmpty) {
      final gatewayUrl = await youtube.getAudioUrl(song.id);
      if (!gatewayUrl.startsWith('yt:')) url = gatewayUrl;
    }
    expect(url, isNotEmpty, reason: 'could not resolve audio URL');

    // Cache it (the second half of the fix).
    final audioPath = await cache.cacheFromUrl(song.id, url);
    expect(audioPath, isNotNull, reason: 'cacheFromUrl returned null');
    final audioFile = File(audioPath!);
    expect(await audioFile.exists(), isTrue);
    expect(await audioFile.length(), greaterThan(50000),
        reason: 'cached audio suspiciously small');

    // Transcribe with the local whisper model.
    final events = <WhisperEvent>[];
    await for (final event in WhisperService.instance.transcribe(
      song: song,
      audioFile: audioFile,
    )) {
      events.add(event);
      // ignore: avoid_print
      print('EVENT: ${event.type} ${event.message ?? ''}');
      if (event.type == WhisperEventType.error) break;
      if (event.type == WhisperEventType.complete) break;
    }

    final errors =
        events.where((e) => e.type == WhisperEventType.error).toList();
    for (final e in errors) {
      // ignore: avoid_print
      print('TRANSCRIBE ERROR: ${e.message}');
    }
    expect(errors, isEmpty, reason: 'transcription emitted error events');

    final segments =
        events.where((e) => e.type == WhisperEventType.segment).toList();
    expect(segments, isNotEmpty, reason: 'transcription produced no segments');
    // ignore: avoid_print
    print('TRANSCRIBE OK: ${segments.length} segments; '
        'first: ${segments.first.segment!.text}');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
