import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:music_app/widgets/cached_thumb.dart';

void main() {
  group('CachedThumb', () {
    testWidgets('empty URL renders fallback immediately', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CachedThumb(imageUrl: '', width: 52, height: 52),
          ),
        ),
      );
      // No CachedNetworkImage in the tree for an empty URL.
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(find.byIcon(Icons.music_note), findsOneWidget);
    });

    test('provider returns a CachedNetworkImageProvider', () {
      final provider = CachedThumb.provider('https://example.com/cover.jpg');
      expect(provider, isA<CachedNetworkImageProvider>());
    });

    test('provider is per-URL', () {
      final a = CachedThumb.provider('https://example.com/a.jpg');
      final b = CachedThumb.provider('https://example.com/b.jpg');
      expect(a == b, isFalse);
      expect(a, CachedThumb.provider('https://example.com/a.jpg'));
    });
  });
}
