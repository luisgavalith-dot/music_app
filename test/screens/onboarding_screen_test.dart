import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_app/l10n/app_localizations.dart';
import 'package:music_app/screens/onboarding_screen.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('renders header, year chips and genre chips', (tester) async {
    await tester.pumpWidget(_wrap(const OnboardingScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Fast Mode'), findsOneWidget);
    expect(find.text('Rock'), findsOneWidget);
    expect(find.text('Jazz'), findsOneWidget);
    // Year chips: current year is present.
    expect(find.text('${DateTime.now().year}'), findsOneWidget);
  });

  testWidgets('get-started button is disabled until year + genre selected',
      (tester) async {
    await tester.pumpWidget(_wrap(const OnboardingScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    final button = tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.text('GET STARTED'),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(button.onPressed, isNull);

    // Select a year and a genre.
    await tester.tap(find.text('${DateTime.now().year}'));
    await tester.pump();
    await tester.tap(find.text('Rock'));
    await tester.pump();

    final enabled = tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.text('GET STARTED'),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(enabled.onPressed, isNotNull);
  });

  testWidgets('genre chips toggle selection', (tester) async {
    await tester.pumpWidget(_wrap(const OnboardingScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Rock'));
    await tester.pump();
    expect(
      tester.widget<FilterChip>(find.ancestor(
        of: find.text('Rock'),
        matching: find.byType(FilterChip),
      )).selected,
      isTrue,
    );

    await tester.tap(find.text('Rock'));
    await tester.pump();
    expect(
      tester.widget<FilterChip>(find.ancestor(
        of: find.text('Rock'),
        matching: find.byType(FilterChip),
      )).selected,
      isFalse,
    );
  });

  testWidgets('year chips are single-select', (tester) async {
    await tester.pumpWidget(_wrap(const OnboardingScreen()));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('${DateTime.now().year}'));
    await tester.pump();
    await tester.tap(find.text('${DateTime.now().year - 1}'));
    await tester.pump();

    expect(
      tester.widget<ChoiceChip>(find.ancestor(
        of: find.text('${DateTime.now().year}'),
        matching: find.byType(ChoiceChip),
      )).selected,
      isFalse,
    );
    expect(
      tester.widget<ChoiceChip>(find.ancestor(
        of: find.text('${DateTime.now().year - 1}'),
        matching: find.byType(ChoiceChip),
      )).selected,
      isTrue,
    );
  });

  testWidgets('saving profile navigates to /home', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      initialRoute: '/onboarding',
      routes: {
        '/onboarding': (_) => const OnboardingScreen(),
        '/home': (_) => const Scaffold(body: Text('home')),
      },
    ));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('${DateTime.now().year}'));
    await tester.pump();
    await tester.tap(find.text('Rock'));
    await tester.pump();
    await tester.tap(find.text('GET STARTED'));
    // saveProfile (async SharedPreferences) + route replacement.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(OnboardingScreen), findsNothing);
  });
}
