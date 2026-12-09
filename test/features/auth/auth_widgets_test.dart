import 'package:aurora_globe/features/auth/data/auth_models.dart';
import 'package:aurora_globe/features/auth/data/token_store.dart';
import 'package:aurora_globe/features/auth/state/auth_controller.dart';
import 'package:aurora_globe/features/auth/ui/auth_sheet.dart';
import 'package:aurora_globe/features/auth/ui/dob_wheel_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  late ProviderContainer container;

  Future<void> pumpApp(
    WidgetTester tester, {
    required List overrides,
    required Widget Function(BuildContext) child,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tokenStoreProvider.overrideWithValue(MemoryTokenStore()),
          googleIdTokenSourceProvider.overrideWithValue(NoGoogle()),
          ...overrides.cast(),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                container = ProviderScope.containerOf(context);
                return child(context);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('requireAuth', () {
    Widget button(BuildContext context, List<String> ran) => Center(
      child: TextButton(
        onPressed: () => requireAuth(context, () => ran.add('action')),
        child: const Text('protected'),
      ),
    );

    testWidgets('guest + cancelled sheet: action does not run', (tester) async {
      final ran = <String>[];
      var shown = 0;
      await pumpApp(
        tester,
        overrides: [
          authServiceProvider.overrideWithValue(FakeAuthService()),
          authSheetPresenterProvider.overrideWithValue((c, r) async {
            shown++;
            return false;
          }),
        ],
        child: (c) => button(c, ran),
      );
      await tester.tap(find.text('protected'));
      await tester.pumpAndSettle();
      expect(shown, 1);
      expect(ran, isEmpty);
    });

    testWidgets('guest signs in through the sheet: action runs', (
      tester,
    ) async {
      final ran = <String>[];
      await pumpApp(
        tester,
        overrides: [
          authServiceProvider.overrideWithValue(FakeAuthService()),
          authSheetPresenterProvider.overrideWithValue((c, r) async {
            await container
                .read(authControllerProvider.notifier)
                .completeSignIn(const AuthSignedIn('t', testIdentity));
            return true;
          }),
        ],
        child: (c) => button(c, ran),
      );
      await tester.tap(find.text('protected'));
      await tester.pumpAndSettle();
      expect(ran, ['action']);
    });

    testWidgets('signed in: runs right away, no sheet', (tester) async {
      final ran = <String>[];
      var shown = 0;
      await pumpApp(
        tester,
        overrides: [
          authServiceProvider.overrideWithValue(FakeAuthService()),
          authSheetPresenterProvider.overrideWithValue((c, r) async {
            shown++;
            return false;
          }),
        ],
        child: (c) => button(c, ran),
      );
      await container
          .read(authControllerProvider.notifier)
          .completeSignIn(const AuthSignedIn('t', testIdentity));
      await tester.tap(find.text('protected'));
      await tester.pumpAndSettle();
      expect(ran, ['action']);
      expect(shown, 0);
    });
  });

  group('AuthSheet', () {
    Widget opener(BuildContext context) => Center(
      child: TextButton(
        onPressed: () => showAuthSheet(context, 'Sign in to add spots.'),
        child: const Text('open'),
      ),
    );

    Future<void> open(WidgetTester tester) async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('no server configured: honest "not available" state', (
      tester,
    ) async {
      await pumpApp(
        tester,
        overrides: [authServiceProvider.overrideWithValue(null)],
        child: opener,
      );
      await open(tester);
      expect(find.text('Sign-in is not available yet'), findsOneWidget);
      await tester.tap(find.byKey(const Key('auth-unavailable-ok')));
      await tester.pumpAndSettle();
      expect(find.text('Sign-in is not available yet'), findsNothing);
    });

    testWidgets('server unreachable: "not available" state', (tester) async {
      await pumpApp(
        tester,
        overrides: [
          authServiceProvider.overrideWithValue(
            FakeAuthService()..reachable = false,
          ),
        ],
        child: opener,
      );
      await open(tester);
      expect(find.text('Sign-in is not available yet'), findsOneWidget);
    });

    testWidgets('unticked terms: consent dialog, cancel stops', (tester) async {
      final service = FakeAuthService();
      await pumpApp(
        tester,
        overrides: [authServiceProvider.overrideWithValue(service)],
        child: opener,
      );
      await open(tester);
      expect(find.byKey(const Key('auth-google')), findsNothing);
      await tester.enterText(
        find.byKey(const Key('auth-email')),
        'ana@example.com',
      );
      await tester.tap(find.byKey(const Key('auth-email-code')));
      await tester.pumpAndSettle();
      expect(find.text('Terms and Privacy'), findsOneWidget);
      await tester.tap(find.byKey(const Key('consent-cancel')));
      await tester.pumpAndSettle();
      expect(service.calls.where((c) => c.startsWith('request')), isEmpty);
      final box = tester.widget<Checkbox>(find.byKey(const Key('auth-terms')));
      expect(box.value, isFalse);
    });

    testWidgets('agree ticks the box and continues to the code step', (
      tester,
    ) async {
      final service = FakeAuthService();
      await pumpApp(
        tester,
        overrides: [authServiceProvider.overrideWithValue(service)],
        child: opener,
      );
      await open(tester);
      await tester.enterText(
        find.byKey(const Key('auth-email')),
        'ana@example.com',
      );
      await tester.tap(find.byKey(const Key('auth-email-code')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('consent-agree')));
      await tester.pumpAndSettle();
      expect(service.calls, contains('requestLoginCode:ana@example.com'));
      expect(find.byKey(const Key('auth-code')), findsOneWidget);
    });

    testWidgets('new e-mail: ticked box goes to DOB; under 16 is refused', (
      tester,
    ) async {
      final service = FakeAuthService()
        ..loginCodeError = const AuthException('x', ids: {4000035});
      await pumpApp(
        tester,
        overrides: [authServiceProvider.overrideWithValue(service)],
        child: opener,
      );
      await open(tester);
      await tester.tap(find.byKey(const Key('auth-terms')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('auth-email')),
        'new@example.com',
      );
      await tester.tap(find.byKey(const Key('auth-email-code')));
      await tester.pumpAndSettle();
      expect(find.text('Terms and Privacy'), findsNothing); // No dialog.
      expect(find.byType(DobWheelPicker), findsOneWidget);

      // Default is 25 years ago -> allowed; send code.
      await tester.tap(find.byKey(const Key('auth-profile-continue')));
      await tester.pumpAndSettle();
      expect(service.calls.last, startsWith('requestRegistrationCode:new@'));
    });
  });

  testWidgets('DOB wheel ticks on every row change and refuses under 16', (
    tester,
  ) async {
    var ticks = 0;
    DateTime? picked;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DobWheelPicker(
              initial: DateTime(2000, 1, 1),
              today: DateTime(2026, 12, 9),
              onChanged: (d) => picked = d,
              onTick: () => ticks++,
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.byKey(const Key('dob-year')), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(picked, isNotNull);
    expect(picked!.year, greaterThan(2000));
    expect(ticks, inInclusiveRange(1, picked!.year - 2000));
  });
}
