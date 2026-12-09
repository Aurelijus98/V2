import 'package:aurora_globe/features/auth/data/auth_models.dart';
import 'package:aurora_globe/features/auth/data/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _node(String name, {int? errorId, String? value}) => {
  'attributes': {'name': name, 'value': ?value},
  'messages': [
    if (errorId != null) {'id': errorId, 'type': 'error', 'text': 'x'},
  ],
};

void main() {
  test('session response -> signed in', () {
    final step = parseFlowResponse(200, {
      'session_token': 'tok',
      'session': {
        'identity': {
          'id': 'i1',
          'traits': {'email': 'a@b.co', 'birthdate': '2000-01-01'},
        },
      },
    }, isRegistration: false);
    expect(step, isA<AuthSignedIn>());
    final s = step as AuthSignedIn;
    expect(s.sessionToken, 'tok');
    expect(s.identity.email, 'a@b.co');
    expect(s.identity.birthdate, '2000-01-01');
  });

  test('sent_email -> code step', () {
    final step = parseFlowResponse(400, {
      'id': 'f1',
      'state': 'sent_email',
      'ui': {'messages': [], 'nodes': []},
    }, isRegistration: true);
    expect(step, isA<AuthCodeSent>());
    expect((step as AuthCodeSent).isRegistration, isTrue);
  });

  test('google new user -> needs profile with prefilled email', () {
    final step = parseFlowResponse(400, {
      'id': 'f2',
      'ui': {
        'messages': [],
        'nodes': [
          _node('traits.email', value: 'g@x.co'),
          _node('traits.birthdate', errorId: 4000002),
          _node('traits.terms_accepted_at', errorId: 4000002),
          _node('traits.terms_version', errorId: 4000002),
        ],
      },
    }, isRegistration: false);
    expect(step, isA<AuthNeedsProfile>());
    expect((step as AuthNeedsProfile).email, 'g@x.co');
  });

  test('no account for code login', () {
    expect(
      () => parseFlowResponse(400, {
        'id': 'f',
        'ui': {
          'messages': [
            {'id': 4000035, 'type': 'error', 'text': 'x'},
          ],
        },
      }, isRegistration: false),
      throwsA(
        isA<AuthException>().having(
          (e) => e.accountDoesNotExist,
          'accountDoesNotExist',
          isTrue,
        ),
      ),
    );
  });

  test('bad credentials message is friendly', () {
    expect(
      () => parseFlowResponse(400, {
        'ui': {
          'messages': [
            {'id': 4000006, 'type': 'error', 'text': 'raw'},
          ],
        },
      }, isRegistration: false),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          'E-mail or password is not correct.',
        ),
      ),
    );
  });

  test('age gate field error is surfaced', () {
    expect(
      () => parseFlowResponse(400, {
        'id': 'f',
        'ui': {
          'messages': [],
          'nodes': [
            {
              'attributes': {'name': 'traits.birthdate'},
              'messages': [
                {
                  'id': 4000001,
                  'type': 'error',
                  'text': 'You must be at least 16 years old.',
                },
              ],
            },
          ],
        },
      }, isRegistration: true),
      throwsA(isA<AuthException>().having((e) => e.underAge, 'underAge', true)),
    );
  });

  test('expired flow', () {
    expect(
      () => parseFlowResponse(410, {}, isRegistration: false),
      throwsA(isA<AuthException>().having((e) => e.statusCode, 'code', 410)),
    );
  });

  test('sign-up traits', () {
    final p = SignUpProfile(
      birthdate: '2000-01-02',
      termsAcceptedAt: DateTime.utc(2026, 12, 9, 10),
      termsVersion: '2026-12-09',
    );
    expect(p.traits(email: 'a@b.co'), {
      'email': 'a@b.co',
      'birthdate': '2000-01-02',
      'terms_accepted_at': '2026-12-09T10:00:00.000Z',
      'terms_version': '2026-12-09',
    });
    expect(p.traits().containsKey('email'), isFalse);
  });
}
