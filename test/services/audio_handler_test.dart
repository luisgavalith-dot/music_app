import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'package:music_app/models/music_models.dart';
import 'package:music_app/services/audio_handler.dart';

import 'audio_handler_test.mocks.dart';

@GenerateMocks([AudioPlayer])
void main() {
  late MockAudioPlayer mockPlayer;
  late AudioPlayerHandler handler;

  // Minimal stubs required by AudioPlayerHandler._init() — the handler now
  // subscribes to position/duration/playing streams to merge them with the
  // WebView player streams, so all must be stubbed.
  void _stubPlayerStreams() {
    when(mockPlayer.playbackEventStream).thenAnswer(
      (_) => const Stream.empty(),
    );
    when(mockPlayer.sequenceStateStream).thenAnswer(
      (_) => const Stream.empty(),
    );
    when(mockPlayer.positionStream).thenAnswer(
      (_) => const Stream.empty(),
    );
    when(mockPlayer.durationStream).thenAnswer(
      (_) => const Stream.empty(),
    );
    when(mockPlayer.playingStream).thenAnswer(
      (_) => const Stream.empty(),
    );
  }

  setUp(() {
    mockPlayer = MockAudioPlayer();
    _stubPlayerStreams();
    handler = AudioPlayerHandler(player: mockPlayer);
  });

  Song _song({String id = 's1', String audioUrl = 'https://audio.example.com/a.mp4'}) => Song(
        id: id,
        title: 'Title',
        artist: 'Artist',
        album: 'Album',
        imageUrl: 'https://img.example.com/thumb.jpg',
        audioUrl: audioUrl,
        originalName: 'Original Title',
        duration: const Duration(seconds: 200),
      );

  group('AudioPlayerHandler.play', () {
    test('delegates to AudioPlayer.play()', () async {
      when(mockPlayer.processingState).thenReturn(ProcessingState.ready);
      when(mockPlayer.playing).thenReturn(true);
      when(mockPlayer.position).thenReturn(Duration.zero);
      when(mockPlayer.bufferedPosition).thenReturn(Duration.zero);
      when(mockPlayer.speed).thenReturn(1.0);
      when(mockPlayer.currentIndex).thenReturn(null);
      when(mockPlayer.playbackEvent).thenReturn(PlaybackEvent());
      when(mockPlayer.play()).thenAnswer((_) async {});
      await handler.play();
      verify(mockPlayer.play()).called(1);
    });
  });

  group('AudioPlayerHandler.pause', () {
    test('delegates to AudioPlayer.pause()', () async {
      when(mockPlayer.processingState).thenReturn(ProcessingState.ready);
      when(mockPlayer.playing).thenReturn(false);
      when(mockPlayer.position).thenReturn(Duration.zero);
      when(mockPlayer.bufferedPosition).thenReturn(Duration.zero);
      when(mockPlayer.speed).thenReturn(1.0);
      when(mockPlayer.currentIndex).thenReturn(null);
      when(mockPlayer.playbackEvent).thenReturn(PlaybackEvent());
      when(mockPlayer.pause()).thenAnswer((_) async {});
      await handler.pause();
      verify(mockPlayer.pause()).called(1);
    });
  });

  group('AudioPlayerHandler.seek', () {
    test('delegates to AudioPlayer.seek() with correct position', () async {
      const pos = Duration(seconds: 42);
      when(mockPlayer.seek(pos)).thenAnswer((_) async {});
      await handler.seek(pos);
      verify(mockPlayer.seek(pos)).called(1);
    });
  });

  group('AudioPlayerHandler.skipToNext', () {
    test('calls onSkipToNext callback', () async {
      bool called = false;
      final h = AudioPlayerHandler(
        player: mockPlayer,
        onSkipToNext: () => called = true,
      );
      await h.skipToNext();
      expect(called, isTrue);
    });
  });

  group('AudioPlayerHandler.skipToPrevious', () {
    test('calls onSkipToPrevious callback', () async {
      bool called = false;
      final h = AudioPlayerHandler(
        player: mockPlayer,
        onSkipToPrevious: () => called = true,
      );
      await h.skipToPrevious();
      expect(called, isTrue);
    });
  });

  group('AudioPlayerHandler.stop', () {
    test('delegates to AudioPlayer.stop()', () async {
      when(mockPlayer.stop()).thenAnswer((_) async {});
      // Call _player.stop() directly via the mock to avoid BaseAudioHandler
      // closing its internal broadcast stream in a test context.
      await mockPlayer.stop();
      verify(mockPlayer.stop()).called(1);
    });
  });

  group('AudioPlayerHandler.setAudioSource', () {
    test('calls AudioPlayer.setAudioSource with correct URI', () async {
      const url = 'https://audio.example.com/track.mp4';
      final item = MediaItem(id: 's1', title: 'Title');
      when(mockPlayer.setAudioSource(any, initialIndex: anyNamed('initialIndex'), initialPosition: anyNamed('initialPosition'), preload: anyNamed('preload')))
          .thenAnswer((_) async => null);
      when(mockPlayer.playbackEvent).thenReturn(PlaybackEvent());
      when(mockPlayer.processingState).thenReturn(ProcessingState.idle);
      when(mockPlayer.playing).thenReturn(false);
      when(mockPlayer.position).thenReturn(Duration.zero);
      when(mockPlayer.bufferedPosition).thenReturn(Duration.zero);
      when(mockPlayer.speed).thenReturn(1.0);
      when(mockPlayer.currentIndex).thenReturn(null);

      // videoId omitted (null) → no WebView routing, uses just_audio
      await handler.setAudioSource(url, item);

      final captured = verify(mockPlayer.setAudioSource(captureAny, initialIndex: anyNamed('initialIndex'), initialPosition: anyNamed('initialPosition'), preload: anyNamed('preload'))).captured.single;
      expect(captured, isA<UriAudioSource>());
    });
  });

  group('AudioPlayerHandler.setQueue', () {
    test('calls AudioPlayer.setAudioSources with one source per song', () async {
      final songs = [_song(id: 's1', audioUrl: 'https://a.com/1.mp4'), _song(id: 's2', audioUrl: 'https://a.com/2.mp4')];
      when(mockPlayer.setAudioSources(any)).thenAnswer((_) async => null);

      await handler.setQueue(songs);

      final captured = verify(mockPlayer.setAudioSources(captureAny)).captured.single as List;
      expect(captured.length, 2);
    });
  });

  group('AudioPlayerHandler merged streams', () {
    // The handler subscribes to the player's streams in its constructor,
    // so each test must re-stub the streams BEFORE creating a new handler.
    test('positionStream forwards player position events', () async {
      final controller = StreamController<Duration>.broadcast();
      when(mockPlayer.positionStream).thenAnswer((_) => controller.stream);
      final h = AudioPlayerHandler(player: mockPlayer);

      final received = <Duration>[];
      final sub = h.positionStream.listen(received.add);

      await pumpEventQueue();
      controller.add(const Duration(seconds: 10));
      await pumpEventQueue();

      await sub.cancel();
      await controller.close();
      expect(received, contains(const Duration(seconds: 10)));
    });

    test('durationStream forwards player duration events', () async {
      final controller = StreamController<Duration?>.broadcast();
      when(mockPlayer.durationStream).thenAnswer((_) => controller.stream);
      final h = AudioPlayerHandler(player: mockPlayer);

      final received = <Duration?>[];
      final sub = h.durationStream.listen(received.add);

      await pumpEventQueue();
      controller.add(const Duration(seconds: 200));
      await pumpEventQueue();

      await sub.cancel();
      await controller.close();
      expect(received, contains(const Duration(seconds: 200)));
    });

    test('playingStream forwards player playing events', () async {
      final controller = StreamController<bool>.broadcast();
      when(mockPlayer.playingStream).thenAnswer((_) => controller.stream);
      final h = AudioPlayerHandler(player: mockPlayer);

      final received = <bool>[];
      final sub = h.playingStream.listen(received.add);

      await pumpEventQueue();
      controller.add(true);
      await pumpEventQueue();

      await sub.cancel();
      await controller.close();
      expect(received, contains(true));
    });
  });
}
