import 'package:dio/dio.dart';

import 'auth_models.dart';

/// Talks to Ory Kratos' native (API) self-service flows. No cookies, no
/// redirects: every successful step returns a `session_token`, which the app
/// then sends as `X-Session-Token`.
class AuthService {
  AuthService({required String baseUrl, Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: _trimSlash(baseUrl),
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
              headers: const {'Accept': 'application/json'},
              // Kratos answers 4xx with a JSON flow that carries the reason.
              validateStatus: (status) => status != null && status < 500,
            ),
          );

  final Dio _dio;

  static String _trimSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  /// True if the server answers `/health/alive` quickly.
  Future<bool> isReachable() async {
    try {
      final res = await _dio.get<dynamic>(
        '/health/alive',
        options: Options(
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
        ),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------- password

  Future<AuthSignedIn> loginWithPassword(String email, String password) async {
    final flow = await _createFlow('login');
    final step = await _submit('login', flow, {
      'method': 'password',
      'identifier': email.trim(),
      'password': password,
    });
    return _expectSignedIn(step);
  }

  Future<AuthSignedIn> registerWithPassword(
    String email,
    String password,
    SignUpProfile profile,
  ) async {
    final flow = await _createFlow('registration');
    final step = await _submit('registration', flow, {
      'method': 'password',
      'password': password,
      'traits': profile.traits(email: email.trim()),
    });
    return _expectSignedIn(step);
  }

  // ------------------------------------------------------- 6-digit e-mail code

  /// Sends a login code. Throws [AuthException] with `accountDoesNotExist`
  /// when the e-mail has no account (the UI then switches to sign-up).
  Future<AuthCodeSent> requestLoginCode(String email) async {
    final flow = await _createFlow('login');
    final step = await _submit('login', flow, {
      'method': 'code',
      'identifier': email.trim(),
    });
    if (step is AuthCodeSent) return step;
    throw const AuthException('Could not send the code. Please try again.');
  }

  Future<AuthSignedIn> submitLoginCode(
    String flowId,
    String email,
    String code,
  ) async {
    final step = await _submit('login', flowId, {
      'method': 'code',
      'identifier': email.trim(),
      'code': code.trim(),
    });
    return _expectSignedIn(step);
  }

  Future<AuthCodeSent> requestRegistrationCode(
    String email,
    SignUpProfile profile,
  ) async {
    final flow = await _createFlow('registration');
    final step = await _submit('registration', flow, {
      'method': 'code',
      'traits': profile.traits(email: email.trim()),
    });
    if (step is AuthCodeSent) return step;
    throw const AuthException('Could not send the code. Please try again.');
  }

  Future<AuthSignedIn> submitRegistrationCode(
    String flowId,
    String email,
    SignUpProfile profile,
    String code,
  ) async {
    final step = await _submit('registration', flowId, {
      'method': 'code',
      'traits': profile.traits(email: email.trim()),
      'code': code.trim(),
    });
    return _expectSignedIn(step);
  }

  // ------------------------------------------------------------------ Google

  /// Native Google sign-in: [idToken] comes from the Google SDK, [nonce] is the
  /// raw nonce given to the SDK. Existing users get a session; new users get
  /// [AuthNeedsProfile] (Kratos needs birthdate + terms) and finish with
  /// [completeGoogleSignUp] on the same flow.
  Future<AuthStep> signInWithGoogle(String idToken, String nonce) async {
    final flow = await _createFlow('login');
    final step = await _submit('login', flow, _google(idToken, nonce));
    if (step is AuthSignedIn || step is AuthNeedsProfile) return step;
    throw const AuthException('Google sign-in did not complete.');
  }

  Future<AuthSignedIn> completeGoogleSignUp(
    String flowId,
    String idToken,
    String nonce,
    SignUpProfile profile,
  ) async {
    final step = await _submit('login', flowId, {
      ..._google(idToken, nonce),
      'traits': profile.traits(),
    });
    return _expectSignedIn(step);
  }

  Map<String, dynamic> _google(String idToken, String nonce) => {
    'method': 'oidc',
    'provider': 'google',
    'id_token': idToken,
    'id_token_nonce': nonce,
  };

  // ----------------------------------------------------------------- session

  /// The identity for [token], or null if the session is gone (401/403).
  Future<AuthIdentity?> whoAmI(String token) async {
    final res = await _call(
      () => _dio.get<dynamic>(
        '/sessions/whoami',
        options: Options(headers: {'X-Session-Token': token}),
      ),
    );
    if (res.statusCode == 401 || res.statusCode == 403) return null;
    final body = _json(res);
    if (res.statusCode != 200 || body['identity'] == null) {
      throw AuthException(
        'Unexpected session response.',
        statusCode: res.statusCode,
      );
    }
    return AuthIdentity.fromJson((body['identity'] as Map).cast());
  }

  /// Revokes the session on the server. Never throws: local sign-out wins.
  Future<void> logout(String token) async {
    try {
      await _dio.delete<dynamic>(
        '/self-service/logout/api',
        data: {'session_token': token},
      );
    } catch (_) {}
  }

  // ---------------------------------------------------------------- plumbing

  Future<String> _createFlow(String kind) async {
    final res = await _call(() => _dio.get<dynamic>('/self-service/$kind/api'));
    final id = _json(res)['id'];
    if (res.statusCode != 200 || id is! String) {
      throw AuthException('Could not start $kind.', statusCode: res.statusCode);
    }
    return id;
  }

  Future<AuthStep> _submit(
    String kind,
    String flowId,
    Map<String, dynamic> body,
  ) async {
    final res = await _call(
      () => _dio.post<dynamic>(
        '/self-service/$kind',
        queryParameters: {'flow': flowId},
        data: body,
        options: Options(contentType: Headers.jsonContentType),
      ),
    );
    return parseFlowResponse(
      res.statusCode ?? 0,
      _json(res),
      isRegistration: kind == 'registration',
    );
  }

  Future<Response<dynamic>> _call(
    Future<Response<dynamic>> Function() send,
  ) async {
    try {
      return await send();
    } on DioException catch (e) {
      final res = e.response;
      if (res != null) {
        // The server answered (5xx), e.g. Kratos' 502 for a bad Google token.
        throw AuthException(
          _fallback(_json(res), res.statusCode ?? 0),
          statusCode: res.statusCode,
        );
      }
      throw AuthUnavailableException(
        'Cannot reach the sign-in server (${e.type.name}).',
      );
    }
  }

  static Map<String, dynamic> _json(Response<dynamic> res) {
    final data = res.data;
    return data is Map ? data.cast<String, dynamic>() : const {};
  }

  static AuthSignedIn _expectSignedIn(AuthStep step) {
    if (step is AuthSignedIn) return step;
    throw const AuthException('Sign-in did not complete. Please try again.');
  }
}

/// Turns one Kratos response into an [AuthStep] or throws [AuthException].
/// Public for tests.
AuthStep parseFlowResponse(
  int status,
  Map<String, dynamic> body, {
  required bool isRegistration,
}) {
  if (status == 200 && body['session_token'] is String) {
    final session = (body['session'] as Map?)?.cast<String, dynamic>();
    final identity = (body['identity'] ?? session?['identity']) as Map?;
    return AuthSignedIn(
      body['session_token'] as String,
      AuthIdentity.fromJson((identity ?? const {}).cast()),
    );
  }
  if (status == 410) {
    throw const AuthException(
      'This step expired. Please start again.',
      statusCode: 410,
    );
  }

  final ui = (body['ui'] as Map?)?.cast<String, dynamic>() ?? const {};
  final ids = <int>{};
  final texts = <String>[];
  for (final m in (ui['messages'] as List? ?? const [])) {
    final map = (m as Map).cast<String, dynamic>();
    if (map['type'] == 'error') {
      ids.add(map['id'] as int? ?? 0);
      texts.add(map['text'] as String? ?? '');
    }
  }
  final fieldErrors = <String, String>{};
  final missing = <String>[];
  String? prefilledEmail;
  for (final n in (ui['nodes'] as List? ?? const [])) {
    final node = (n as Map).cast<String, dynamic>();
    final attrs = (node['attributes'] as Map?)?.cast<String, dynamic>() ?? {};
    final name = attrs['name'] as String? ?? '';
    if (name == 'traits.email' && attrs['value'] is String) {
      prefilledEmail = attrs['value'] as String;
    }
    for (final m in (node['messages'] as List? ?? const [])) {
      final map = (m as Map).cast<String, dynamic>();
      if (map['type'] != 'error') continue;
      final id = map['id'] as int? ?? 0;
      ids.add(id);
      fieldErrors[name] = friendlyText(id, map['text'] as String? ?? '');
      if (id == 4000002) missing.add(name); // "Property X is missing."
    }
  }

  // Code was e-mailed (state moves to sent_email and there is no error).
  if (body['state'] == 'sent_email' && fieldErrors.isEmpty && texts.isEmpty) {
    return AuthCodeSent(body['id'] as String, isRegistration: isRegistration);
  }

  // Google login of a new user: only profile traits are missing.
  const profileTraits = {
    'traits.birthdate',
    'traits.terms_accepted_at',
    'traits.terms_version',
  };
  if (missing.isNotEmpty &&
      missing.every(profileTraits.contains) &&
      fieldErrors.keys.every(profileTraits.contains) &&
      texts.isEmpty &&
      body['id'] is String) {
    return AuthNeedsProfile(body['id'] as String, email: prefilledEmail);
  }

  final first = texts.isNotEmpty
      ? friendlyText(ids.first, texts.first)
      : (fieldErrors.values.isNotEmpty
            ? fieldErrors.values.first
            : _fallback(body, status));
  throw AuthException(
    first,
    ids: ids,
    fieldErrors: fieldErrors,
    statusCode: status,
  );
}

String _fallback(Map<String, dynamic> body, int status) {
  final error = (body['error'] as Map?)?.cast<String, dynamic>();
  final reason = error?['reason'] as String?;
  if (reason != null && reason.contains('nonce')) {
    return 'Google sign-in could not be verified. Please try again.';
  }
  if (reason != null && reason.contains('id_token')) {
    return 'Google sign-in could not be verified. Please try again.';
  }
  return 'Something went wrong ($status). Please try again.';
}

/// Short, friendly versions of the Kratos messages users actually see.
String friendlyText(int id, String text) => switch (id) {
  4000006 => 'E-mail or password is not correct.',
  4000007 => 'An account with this e-mail already exists. Sign in instead.',
  4000035 => 'No account with this e-mail yet.',
  4010008 ||
  4040003 ||
  4000036 => 'That code is not valid or has expired. Request a new one.',
  4000005 => 'Please choose a stronger password.',
  _ => text,
};
