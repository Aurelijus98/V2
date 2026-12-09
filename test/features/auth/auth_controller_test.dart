import 'package:aurora_globe/features/auth/data/auth_models.dart';
import 'package:aurora_globe/features/auth/data/token_store.dart';
import 'package:aurora_globe/features/auth/state/auth_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

ProviderContainer _container(FakeAuthService? service, MemoryTokenStore store) {
  final c = ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(service),
      tokenStoreProvider.overrideWithValue(store),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Future<AuthState> _settle(ProviderContainer c) async {
  c.read(authControllerProvider);
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  return c.read(authControllerProvider);
}

void main() {
  test('starts loading, then guest without a token', () async {
    final c = _container(FakeAuthService(), MemoryTokenStore());
    expect(c.read(authControllerProvider), isA<AuthLoading>());
    expect(await _settle(c), isA<AuthGuest>());
  });

  test('guest when no server is configured', () async {
    final c = _container(null, MemoryTokenStore('tok'));
    expect(await _settle(c), isA<AuthGuest>());
  });

  test('restores a valid saved session', () async {
    final service = FakeAuthService();
    final c = _container(service, MemoryTokenStore('tok'));
    final s = await _settle(c);
    expect(s, isA<AuthAuthenticated>());
    expect((s as AuthAuthenticated).identity.email, testIdentity.email);
    expect(service.calls, contains('whoAmI:tok'));
  });

  test('revoked token is cleared', () async {
    final store = MemoryTokenStore('old');
    final c = _container(FakeAuthService()..whoAmIResult = null, store);
    expect(await _settle(c), isA<AuthGuest>());
    expect(store.token, isNull);
  });

  test('unreachable server: guest but the token is kept', () async {
    final store = MemoryTokenStore('tok');
    final c = _container(FakeAuthService()..whoAmIThrows = true, store);
    expect(await _settle(c), isA<AuthGuest>());
    expect(store.token, 'tok');
  });

  test('completeSignIn stores the token; logout clears it', () async {
    final service = FakeAuthService();
    final store = MemoryTokenStore();
    final c = _container(service, store);
    await _settle(c);
    await c
        .read(authControllerProvider.notifier)
        .completeSignIn(const AuthSignedIn('new', testIdentity));
    expect(c.read(authControllerProvider), isA<AuthAuthenticated>());
    expect(store.token, 'new');
    await c.read(authControllerProvider.notifier).logout();
    expect(c.read(authControllerProvider), isA<AuthGuest>());
    expect(store.token, isNull);
    expect(service.calls, contains('logout:new'));
  });

  test('a sign-in during start-up restore is not overwritten', () async {
    final store = MemoryTokenStore();
    final c = _container(FakeAuthService(), store);
    c.read(authControllerProvider); // Starts restore (microtask).
    await c
        .read(authControllerProvider.notifier)
        .completeSignIn(const AuthSignedIn('fresh', testIdentity));
    expect(await _settle(c), isA<AuthAuthenticated>());
    expect(store.token, 'fresh');
  });

  group('ensureConsent', () {
    test('already accepted: no dialog', () async {
      var asked = 0;
      final ok = await ensureConsent(
        accepted: true,
        askUser: () async {
          asked++;
          return true;
        },
        markAccepted: () => fail('should not mark'),
      );
      expect(ok, isTrue);
      expect(asked, 0);
    });

    test('agree marks accepted and continues', () async {
      var marked = false;
      final ok = await ensureConsent(
        accepted: false,
        askUser: () async => true,
        markAccepted: () => marked = true,
      );
      expect(ok, isTrue);
      expect(marked, isTrue);
    });

    test('cancel or dismiss stops', () async {
      for (final answer in [false, null]) {
        var marked = false;
        final ok = await ensureConsent(
          accepted: false,
          askUser: () async => answer,
          markAccepted: () => marked = true,
        );
        expect(ok, isFalse);
        expect(marked, isFalse);
      }
    });
  });
}
