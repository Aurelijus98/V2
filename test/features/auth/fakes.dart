import 'package:aurora_globe/features/auth/data/auth_models.dart';
import 'package:aurora_globe/features/auth/data/auth_service.dart';
import 'package:aurora_globe/features/auth/platform/google_id_token.dart';

const testIdentity = AuthIdentity(id: 'id-1', email: 'ana@example.com');

/// Scriptable [AuthService] without any network.
class FakeAuthService extends AuthService {
  FakeAuthService() : super(baseUrl: 'http://fake');

  bool reachable = true;
  AuthIdentity? whoAmIResult = testIdentity;
  bool whoAmIThrows = false;
  AuthException? loginCodeError;
  final List<String> calls = [];

  @override
  Future<bool> isReachable() async {
    calls.add('isReachable');
    return reachable;
  }

  @override
  Future<AuthIdentity?> whoAmI(String token) async {
    calls.add('whoAmI:$token');
    if (whoAmIThrows) throw const AuthUnavailableException();
    return whoAmIResult;
  }

  @override
  Future<void> logout(String token) async => calls.add('logout:$token');

  @override
  Future<AuthCodeSent> requestLoginCode(String email) async {
    calls.add('requestLoginCode:$email');
    if (loginCodeError case final e?) throw e;
    return const AuthCodeSent('flow-1', isRegistration: false);
  }

  @override
  Future<AuthCodeSent> requestRegistrationCode(
    String email,
    SignUpProfile profile,
  ) async {
    calls.add('requestRegistrationCode:$email:${profile.birthdate}');
    return const AuthCodeSent('flow-2', isRegistration: true);
  }

  @override
  Future<AuthSignedIn> loginWithPassword(String email, String password) async {
    calls.add('loginWithPassword:$email');
    return const AuthSignedIn('tok-pw', testIdentity);
  }
}

class NoGoogle implements GoogleIdTokenSource {
  @override
  bool get isAvailable => false;
  @override
  Future<GoogleIdToken?> signIn() async => null;
}
