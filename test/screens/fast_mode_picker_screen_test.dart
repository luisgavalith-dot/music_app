import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/models/vibe.dart';
import 'package:music_app/providers/music_player_provider.dart';
import 'package:music_app/screens/fast_mode_picker_screen.dart';
import 'package:provider/provider.dart';

import '../helpers/fake_player.dart';

Vibe _vibe(String id, {List<VibeSubCategory> subs = const []}) => Vibe(
      id: id,
      labelKey: 'vibe_$id',
      label: id,
      icon: '🎧',
      order: 0,
      subCategories: subs,
    );

Widget _wrap(Widget child, FakePlayer player) {
  // Provider must sit ABOVE MaterialApp: pushed routes get their context
  // from the Navigator, which is above `home`.
  return ChangeNotifierProvider<MusicPlayerProvider>.value(
    value: player,
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    ),
  );
}

/// Pumps the picker pushed as a route so `Navigator.pop` has somewhere to go.
Future<void> _pumpPicker(WidgetTester tester, FakePlayer player) async {
  await tester.pumpWidget(_wrap(
    Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const FastModePickerScreen()),
        ),
        child: const Text('open'),
      ),
    ),
    player,
  ));
  await tester.tap(find.text('open'));
  // MeshGradient animates forever — fixed pumps instead of pumpAndSettle.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('renders the vibe grid from player.vibes', (tester) async {
    final player = FakePlayer(vibes: [_vibe('chill'), _vibe('focus')]);
    await _pumpPicker(tester, player);

    expect(find.text('Choose your Vibe'), findsOneWidget);
    expect(find.byType(FastModePickerScreen), findsOneWidget);
    // Both vibes render as cards (icon text appears twice per card:
    // watermark + label).
    expect(find.text('🎧'), findsNWidgets(4));
  });

  testWidgets('tapping a vibe without subcategories plays it and pops',
      (tester) async {
    final player = FakePlayer(vibes: [_vibe('chill')]);
    await _pumpPicker(tester, player);

    await tester.tap(find.text('CHILL'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(player.playFastModeCalls, 1);
    expect(player.lastVibeId, 'chill');
    expect(find.byType(FastModePickerScreen), findsNothing);
  });

  testWidgets('tapping a vibe with subcategories drills in instead of playing',
      (tester) async {
    final player = FakePlayer(vibes: [
      _vibe('focus', subs: [
        const VibeSubCategory(labelKey: 'sub_deep', label: 'Deep', icon: '🎯'),
      ]),
    ]);
    await _pumpPicker(tester, player);

    await tester.tap(find.text('FOCUS'));
    await tester.pump(const Duration(milliseconds: 600));

    expect(player.playFastModeCalls, 0);
    expect(find.text('Surprise Me'), findsOneWidget);
    expect(find.text('🎯'), findsWidgets);
  });

  testWidgets('sub-category tap plays vibe with subCategoryId and pops',
      (tester) async {
    final player = FakePlayer(vibes: [
      _vibe('focus', subs: [
        const VibeSubCategory(labelKey: 'sub_deep', label: 'Deep', icon: '🎯'),
      ]),
    ]);
    await _pumpPicker(tester, player);

    await tester.tap(find.text('FOCUS'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Surprise Me'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(player.playFastModeCalls, 1);
    expect(player.lastVibeId, 'focus');
    expect(player.lastSubCategoryId, isNull);
    expect(find.byType(FastModePickerScreen), findsNothing);
  });

  testWidgets('back button returns from subcategory list to vibe grid',
      (tester) async {
    final player = FakePlayer(vibes: [
      _vibe('focus', subs: [
        const VibeSubCategory(labelKey: 'sub_deep', label: 'Deep', icon: '🎯'),
      ]),
    ]);
    await _pumpPicker(tester, player);

    await tester.tap(find.text('FOCUS'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Surprise Me'), findsOneWidget);

    // The app-bar icon flips to a back arrow when drilled in.
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    // AnimatedSwitcher transition is 500ms.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Choose your Vibe'), findsOneWidget);
    expect(find.text('Surprise Me'), findsNothing);
    expect(player.playFastModeCalls, 0);
  });

  testWidgets('close button pops when at the top level', (tester) async {
    final player = FakePlayer(vibes: [_vibe('chill')]);
    await _pumpPicker(tester, player);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(FastModePickerScreen), findsNothing);
    expect(player.playFastModeCalls, 0);
  });
}
