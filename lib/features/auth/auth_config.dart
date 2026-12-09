/// Build-time auth settings (`--dart-define`). Nothing here is secret.
///
/// `KRATOS_URL`: public URL of the Ory Kratos server, e.g. `https://auth.veromaps.com`.
/// Empty means "no auth server yet": the sign-in sheet then says so honestly.
/// `GOOGLE_SERVER_CLIENT_ID`: the Google *web* OAuth client ID. Google issues the
/// id_token for this audience; Kratos is configured with the same ID.
abstract final class AuthConfig {
  static const String kratosUrl = String.fromEnvironment('KRATOS_URL');
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
  );

  /// Kratos native (API) flows reject browser requests (they carry an `Origin`
  /// header), so the web build cannot sign in yet; it needs Kratos browser flows
  /// with cookies on a shared domain. `--dart-define=AUTH_WEB=true` is only for
  /// local tests behind a proxy that strips `Origin`.
  static const bool webSignIn = bool.fromEnvironment('AUTH_WEB');

  /// Version of the Terms/Privacy text the user agrees to (stored on the identity).
  static const String termsVersion = '2026-12-09';

  static const int minimumAge = 16;
}
