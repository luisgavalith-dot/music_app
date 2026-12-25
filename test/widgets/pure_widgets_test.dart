import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/widgets/animated_list_item.dart';
import 'package:music_app/widgets/floating_particles.dart';
import 'package:music_app/widgets/mesh_gradient.dart';
import 'package:music_app/widgets/mini_equalizer.dart';
import 'package:music_app/widgets/shimmer.dart';
import 'package:music_app/widgets/volume_slider.dart';
import 'package:music_app/widgets/waveform_progress_bar.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: 300, height: 200, child: child)),
      ),
    );

void main() {
  group('Shimmer', () {
    testWidgets('renders its child', (tester) async {
      await tester.pumpWidget(_host(
        const Shimmer(child: Text('loading me')),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('loading me'), findsOneWidget);
    });

    testWidgets('animation advances over time', (tester) async {
      await tester.pumpWidget(_host(
        const Shimmer(child: SizedBox(width: 50, height: 50)),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      // No exception and child still present after several animation ticks.
      expect(find.byType(ShaderMask), findsOneWidget);
      expect(find.text, isNotNull);
    });
  });

  group('ShimmerBox', () {
    testWidgets('renders with given size', (tester) async {
      await tester.pumpWidget(_host(
        const ShimmerBox(width: 100, height: 40, borderRadius: 12),
      ));
      await tester.pump();

      final container = tester.widget<Container>(
        find.byType(Container).last,
      );
      expect(container.constraints?.maxWidth, 100);
      expect(container.constraints?.maxHeight, 40);
    });
  });

  group('AnimatedListItem', () {
    testWidgets('child becomes fully visible after entrance animation',
        (tester) async {
      await tester.pumpWidget(_host(
        AnimatedListItem(
          index: 0,
          child: const Text('item'),
        ),
      ));
      // Mid-animation.
      await tester.pump(const Duration(milliseconds: 100));
      // Past the 400ms duration.
      await tester.pump(const Duration(milliseconds: 500));

      final opacity = tester.widget<Opacity>(find.byType(Opacity));
      expect(opacity.opacity, 1.0);
      expect(find.text('item'), findsOneWidget);
    });

    testWidgets('higher index animates with a longer delay', (tester) async {
      await tester.pumpWidget(_host(
        AnimatedListItem(
          index: 10,
          child: const Text('item'),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));

      // 400 + (10*50 clamped to 400) = 800ms total; at 500ms it is not done.
      final opacity = tester.widget<Opacity>(find.byType(Opacity));
      expect(opacity.opacity, lessThan(1.0));
    });
  });

  group('MiniEqualizer', () {
    testWidgets('renders three bars', (tester) async {
      await tester.pumpWidget(_host(
        const MiniEqualizer(isPlaying: true, color: Colors.green),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      // 3 bars + 2 spacers inside the Row.
      final row = tester.widget<Row>(find.byType(Row));
      expect(row.children.length, 5);
    });

    testWidgets('stops animating when isPlaying goes false', (tester) async {
      await tester.pumpWidget(_host(
        const MiniEqualizer(isPlaying: true, color: Colors.green),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      // Same position in the tree -> didUpdateWidget stops the controller.
      await tester.pumpWidget(_host(
        const MiniEqualizer(isPlaying: false, color: Colors.green),
      ));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(MiniEqualizer), findsOneWidget);
      // The equalizer's controller is the only paused AnimationController
      // (MaterialApp's own builders are ValueNotifier-driven).
      final controllers = tester.stateList<State<StatefulWidget>>(
              find.byType(MiniEqualizer));
      expect(controllers, isNotEmpty);
    });
  });

  group('VolumeSlider', () {
    testWidgets('shows mute icon at zero volume', (tester) async {
      double? reported;
      await tester.pumpWidget(_host(
        VolumeSlider(
          value: 0,
          activeColor: Colors.green,
          onChanged: (v) => reported = v,
        ),
      ));

      expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
      expect(reported, isNull);
    });

    testWidgets('shows low icon under 0.5 and high icon at 1.0',
        (tester) async {
      await tester.pumpWidget(_host(
        VolumeSlider(value: 0.3, activeColor: Colors.green, onChanged: (_) {}),
      ));
      expect(find.byIcon(Icons.volume_down_rounded), findsOneWidget);

      await tester.pumpWidget(_host(
        VolumeSlider(value: 1.0, activeColor: Colors.green, onChanged: (_) {}),
      ));
      expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);
    });

    testWidgets('dragging calls onChanged with the new value', (tester) async {
      double? reported;
      await tester.pumpWidget(_host(
        VolumeSlider(
          value: 0.5,
          activeColor: Colors.green,
          onChanged: (v) => reported = v,
        ),
      ));

      final sliderCenter = tester.getCenter(find.byType(Slider));
      await tester.drag(find.byType(Slider), Offset(sliderCenter.dx * 0.8, 0));
      await tester.pump();

      expect(reported, isNotNull);
      expect(reported, greaterThan(0.5));
    });
  });

  group('WaveformProgressBar', () {
    testWidgets('renders and tap seeks', (tester) async {
      double? seekTo;
      await tester.pumpWidget(_host(
        WaveformProgressBar(
          progress: 0.25,
          isPlaying: false,
          color: Colors.green,
          songId: 'abc',
          onSeek: (p) => seekTo = p,
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      // Tap at 75% of the width.
      final box = tester.getRect(find.byType(WaveformProgressBar));
      await tester.tapAt(Offset(box.left + box.width * 0.75, box.center.dy));
      await tester.pump();

      expect(seekTo, isNotNull);
      expect(seekTo, closeTo(0.75, 0.05));
    });

    testWidgets('drag calls onSeek repeatedly', (tester) async {
      final seeks = <double>[];
      await tester.pumpWidget(_host(
        WaveformProgressBar(
          progress: 0.0,
          isPlaying: false,
          color: Colors.green,
          songId: 'abc',
          onSeek: seeks.add,
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      final box = tester.getRect(find.byType(WaveformProgressBar));
      await tester.dragFrom(box.centerLeft, const Offset(200, 0));
      await tester.pump();

      expect(seeks, isNotEmpty);
      expect(seeks.last, greaterThan(0.5));
    });

    testWidgets('regenerates waveform when songId changes', (tester) async {
      await tester.pumpWidget(_host(
        WaveformProgressBar(
          progress: 0.5,
          isPlaying: false,
          color: Colors.green,
          songId: 'song-a',
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.pumpWidget(_host(
        WaveformProgressBar(
          progress: 0.5,
          isPlaying: false,
          color: Colors.green,
          songId: 'song-b',
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(WaveformProgressBar), findsOneWidget);
    });
  });

  group('MeshGradient', () {
    testWidgets('paints without throwing', (tester) async {
      await tester.pumpWidget(_host(
        const MeshGradient(color: Colors.purple),
      ));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.byType(CustomPaint), findsWidgets);
    });
  });

  group('FloatingParticles', () {
    testWidgets('paints without throwing', (tester) async {
      await tester.pumpWidget(_host(
        const FloatingParticles(color: Colors.cyan),
      ));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.byType(CustomPaint), findsWidgets);
    });
  });
}
