import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_app/providers/auth_provider.dart';
import 'package:music_app/screens/login_screen.dart';

import '../helpers/mock_firebase.mocks.dart';

Widget _wrap(Widget child, AuthProvider auth) {
  return ChangeNotifierProvider<AuthProvider>.value(
    value: auth,
    child: MaterialApp(home: child),
  );
}

/// Pumps [LoginScreen] pushed as a route so `Navigator.pop` has somewhere
/// to go.
Future<void> _pumpLogin(WidgetTester tester, AuthProvider auth) async {
  await tester.pumpWidget(_wrap(
    Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        ),
        child: const Text('open'),
      ),
    ),
    auth,
  ));
  await tester.tap(find.text('open'));
  // MeshGradient/FloatingParticles animate forever, so pumpAndSettle would
  // never settle — use fixed pumps for the route transition.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('renders title, subtitle and both buttons', (tester) async {
    final auth = AuthProvider(
      auth: MockFirebaseAuth(),
      googleSignIn: MockGoogleSignIn(),
    );
    await _pumpLogin(tester, auth);

    expect(find.text('Music App'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Skip for now'), findsOneWidget);
  });

  testWidgets('tap sign-in calls signInWithGoogle and pops on success',
      (tester) async {
    final mockAuth = MockFirebaseAuth();
    final mockGoogle = MockGoogleSignIn();
    // Stub the full success chain: Google sign-in -> credentials ->
    // Firebase sign-in.
    final mockAccount = MockGoogleSignInAccount();
    final mockGoogleAuth = MockGoogleSignInAuthentication();
    when(mockGoogle.signIn()).thenAnswer((_) async => mockAccount);
    when(mockAccount.authentication).thenAnswer((_) async => mockGoogleAuth);
    when(mockGoogleAuth.accessToken).thenReturn('token');
    when(mockGoogleAuth.idToken).thenReturn('id-token');
    when(mockAuth.signInWithCredential(any))
        .thenAnswer((_) async => MockUserCredential());
    final auth = AuthProvider(
      auth: mockAuth,
      googleSignIn: mockGoogle,
      debugBypassAuth: false,
    );
    await _pumpLogin(tester, auth);

    await tester.tap(find.text('Continue with Google'));
    await tester.pump();

    // The provider delegates to the injected mocks.
    verify(mockGoogle.signIn()).called(1);

    // Success -> the login route is popped.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Music App'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('shows a spinner while sign-in is in flight', (tester) async {
    final mockGoogle = MockGoogleSignIn();
    // Never-completing future keeps the button in its busy state.
    when(mockGoogle.signIn()).thenAnswer((_) => Completer<GoogleSignInAccount?>().future);
    final auth = AuthProvider(
      auth: MockFirebaseAuth(),
      googleSignIn: mockGoogle,
      debugBypassAuth: false,
    );
    await _pumpLogin(tester, auth);

    await tester.tap(find.text('Continue with Google'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Continue with Google'), findsNothing);
  });

  testWidgets('stays on screen when sign-in fails', (tester) async {
    final mockGoogle = MockGoogleSignIn();
    when(mockGoogle.signIn()).thenAnswer((_) async => null); // user cancelled
    final auth = AuthProvider(
      auth: MockFirebaseAuth(),
      googleSignIn: mockGoogle,
      debugBypassAuth: false,
    );
    await _pumpLogin(tester, auth);

    await tester.tap(find.text('Continue with Google'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Cancelled sign-in -> no pop, buttons are back.
    expect(find.text('Music App'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
  });

  testWidgets('skip button pops without calling sign-in', (tester) async {
    final mockGoogle = MockGoogleSignIn();
    final auth = AuthProvider(
      auth: MockFirebaseAuth(),
      googleSignIn: mockGoogle,
      debugBypassAuth: false,
    );
    await _pumpLogin(tester, auth);

    await tester.tap(find.text('Skip for now'));
    // Pump through the full pop transition.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    verifyNever(mockGoogle.signIn());
    expect(find.text('Music App'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
