/// The signed-in user, as returned by Kratos (`identity.traits`).
class AuthIdentity {
  const AuthIdentity({
    required this.id,
    required this.email,
    this.username,
    this.avatar,
    this.birthdate,
    this.termsVersion,
  });

  factory AuthIdentity.fromJson(Map<String, dynamic> json) {
    final traits =
        (json['traits'] as Map?)?.cast<String, dynamic>() ?? const {};
    return AuthIdentity(
      id: json['id'] as String? ?? '',
      email: traits['email'] as String? ?? '',
      username: traits['username'] as String?,
      avatar: traits['avatar'] as String?,
      birthdate: traits['birthdate'] as String?,
      termsVersion: traits['terms_version'] as String?,
    );
  }

  final String id;
  final String email;
  final String? username;
  final String? avatar;
  final String? birthdate;
  final String? termsVersion;
}

/// Profile data collected at sign-up (on top of e-mail).
class SignUpProfile {
  const SignUpProfile({
    required this.birthdate,
    required this.termsAcceptedAt,
    required this.termsVersion,
    this.username,
  });

  final String birthdate; // YYYY-MM-DD
  final DateTime termsAcceptedAt;
  final String termsVersion;
  final String? username;

  Map<String, dynamic> traits({String? email}) => {
    'email': ?email,
    'birthdate': birthdate,
    'terms_accepted_at': termsAcceptedAt.toUtc().toIso8601String(),
    'terms_version': termsVersion,
    if (username != null && username!.isNotEmpty) 'username': username,
  };
}

/// Result of one step of a Kratos native flow.
sealed class AuthStep {
  const AuthStep();
}

/// Done: Kratos issued a session.
class AuthSignedIn extends AuthStep {
  const AuthSignedIn(this.sessionToken, this.identity);
  final String sessionToken;
  final AuthIdentity identity;
}

/// A 6-digit code was e-mailed; submit it to [flowId].
class AuthCodeSent extends AuthStep {
  const AuthCodeSent(this.flowId, {required this.isRegistration});
  final String flowId;
  final bool isRegistration;
}

/// Google sign-in of a new user: Kratos needs birthdate + terms to finish.
class AuthNeedsProfile extends AuthStep {
  const AuthNeedsProfile(this.flowId, {this.email});
  final String flowId;
  final String? email;
}

/// A failed step with a human readable reason.
class AuthException implements Exception {
  const AuthException(
    this.message, {
    this.ids = const {},
    this.fieldErrors = const {},
    this.statusCode,
  });

  final String message;
  final Set<int> ids;
  final Map<String, String> fieldErrors; // e.g. 'traits.birthdate' -> text
  final int? statusCode;

  /// Code login for an e-mail that has no account yet.
  bool get accountDoesNotExist => ids.contains(4000035);
  bool get invalidCredentials => ids.contains(4000006);
  bool get accountExists => ids.contains(4000007);
  bool get underAge => fieldErrors['traits.birthdate']?.contains('16') ?? false;

  @override
  String toString() => 'AuthException($statusCode, $ids, $message)';
}

/// The auth server could not be reached (or none is configured).
class AuthUnavailableException implements Exception {
  const AuthUnavailableException([
    this.reason = 'Sign-in is not available yet.',
  ]);
  final String reason;
  @override
  String toString() => 'AuthUnavailableException($reason)';
}
