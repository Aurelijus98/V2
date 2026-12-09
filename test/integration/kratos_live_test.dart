// Live test against the local Kratos stack in server/auth (skipped otherwise):
//   KRATOS_IT_URL=http://localhost:4433 [MAILPIT_URL=http://localhost:8025] \
//   [GOOGLE_MOCK=1] flutter test test/integration
// GOOGLE_MOCK=1 needs the docker-compose.google-mock.yml override (fake Google).
import 'dart:io';
import 'dart:math';

import 'package:aurora_globe/features/auth/data/auth_models.dart';
import 'package:aurora_globe/features/auth/data/auth_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

final _env = Platform.environment;
final _kratos = _env['KRATOS_IT_URL'] ?? '';
final _mailpit = _env['MAILPIT_URL'] ?? 'http://localhost:8025';
final _googleMock = _env['GOOGLE_MOCK'] == '1';

String _email(String tag) =>
    'it-$tag-${DateTime.now().microsecondsSinceEpoch}@example.com';

SignUpProfile _profile({String birthdate = '1995-05-05'}) => SignUpProfile(
  birthdate: birthdate,
  termsAcceptedAt: DateTime.now(),
  termsVersion: '2026-12-09',
);

Future<String> _codeFor(String email) async {
  final dio = Dio(BaseOptions(baseUrl: _mailpit));
  for (var i = 0; i < 40; i++) {
    final res = await dio.get<Map<String, dynamic>>(
      '/api/v1/search',
      queryParameters: {'query': 'to:"$email"'},
    );
    final messages = (res.data?['messages'] as List?) ?? const [];
    if (messages.isNotEmpty) {
      final id = (messages.first as Map)['ID'];
      final msg = await dio.get<Map<String, dynamic>>('/api/v1/message/$id');
      final text = msg.data?['Text'] as String? ?? '';
      final code = RegExp(r'\b(\d{6})\b').firstMatch(text)?.group(1);
      if (code != null) return code;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  throw StateError('No code e-mail arrived');
}

String _mint(String email, String nonce) {
  final r = Process.runSync(
    'python3',
    ['server/auth/google-mock/mint.py', email, nonce],
    environment: {'GOOGLE_CLIENT_ID': 'mock-web.apps.googleusercontent.com'},
  );
  if (r.exitCode != 0) throw StateError('mint failed: ${r.stderr}');
  return (r.stdout as String).trim();
}

String _nonce() {
  final rnd = Random.secure();
  return List.generate(32, (_) => rnd.nextInt(16).toRadixString(16)).join();
}

void main() {
  final skip = _kratos.isEmpty ? 'set KRATOS_IT_URL to run' : null;
  late AuthService auth;
  setUp(() => auth = AuthService(baseUrl: _kratos));

  test('password: register, whoami, login, logout revokes', () async {
    expect(await auth.isReachable(), isTrue);
    final email = _email('pw');
    final reg = await auth.registerWithPassword(
      email,
      'Vero-test-pass-91!',
      _profile(),
    );
    expect(reg.identity.email, email);
    expect((await auth.whoAmI(reg.sessionToken))?.email, email);

    await expectLater(
      auth.registerWithPassword(email, 'Vero-test-pass-91!', _profile()),
      throwsA(isA<AuthException>()),
    );
    await expectLater(
      auth.loginWithPassword(email, 'wrong-password-123'),
      throwsA(
        isA<AuthException>().having((e) => e.invalidCredentials, 'bad', true),
      ),
    );

    final login = await auth.loginWithPassword(email, 'Vero-test-pass-91!');
    await auth.logout(login.sessionToken);
    expect(await auth.whoAmI(login.sessionToken), isNull);
  }, skip: skip);

  test('e-mail code: unknown -> sign-up by code, then login by code', () async {
    final email = _email('code');
    await expectLater(
      auth.requestLoginCode(email),
      throwsA(
        isA<AuthException>().having((e) => e.accountDoesNotExist, 'new', true),
      ),
    );
    // The same traits must be sent with the code (Kratos compares them).
    final profile = _profile();
    final reg = await auth.requestRegistrationCode(email, profile);
    expect(reg.isRegistration, isTrue);
    final signedUp = await auth.submitRegistrationCode(
      reg.flowId,
      email,
      profile,
      await _codeFor(email),
    );
    expect(signedUp.identity.email, email);

    final login = await auth.requestLoginCode(email);
    // A second mail arrives; wait until it differs from the first code.
    await Future<void>.delayed(const Duration(seconds: 1));
    final code = await _codeFor(email);
    final s = await auth.submitLoginCode(login.flowId, email, code);
    expect((await auth.whoAmI(s.sessionToken))?.email, email);
  }, skip: skip);

  test('age gate: under 16 is refused server-side', () async {
    await expectLater(
      auth.registerWithPassword(
        _email('young'),
        'Vero-test-pass-91!',
        _profile(birthdate: '${DateTime.now().year - 15}-01-01'),
      ),
      throwsA(isA<AuthException>().having((e) => e.underAge, 'underAge', true)),
    );
  }, skip: skip);

  test(
    'google (mock): new user -> profile -> account; then plain login',
    () async {
      final email = _email('g');
      var nonce = _nonce();
      final step = await auth.signInWithGoogle(_mint(email, nonce), nonce);
      expect(step, isA<AuthNeedsProfile>());
      final done = await auth.completeGoogleSignUp(
        (step as AuthNeedsProfile).flowId,
        _mint(email, nonce),
        nonce,
        _profile(),
      );
      expect(done.identity.email, email);

      nonce = _nonce();
      final again = await auth.signInWithGoogle(_mint(email, nonce), nonce);
      expect(again, isA<AuthSignedIn>());

      // A token minted for a different nonce must be refused.
      await expectLater(
        auth.signInWithGoogle(_mint(email, _nonce()), _nonce()),
        throwsA(isA<AuthException>()),
      );
    },
    skip: skip ?? (_googleMock ? null : 'set GOOGLE_MOCK=1'),
  );

  test('google (mock): under 16 cannot finish sign-up', () async {
    final email = _email('gy');
    final nonce = _nonce();
    final step = await auth.signInWithGoogle(_mint(email, nonce), nonce);
    await expectLater(
      auth.completeGoogleSignUp(
        (step as AuthNeedsProfile).flowId,
        _mint(email, nonce),
        nonce,
        _profile(birthdate: '${DateTime.now().year - 14}-06-01'),
      ),
      throwsA(isA<AuthException>()),
    );
  }, skip: skip ?? (_googleMock ? null : 'set GOOGLE_MOCK=1'));
}
