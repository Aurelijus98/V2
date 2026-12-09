import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth_config.dart';
import '../data/auth_models.dart';
import '../data/auth_service.dart';
import '../data/token_store.dart';
import '../platform/google_id_token.dart';

/// Who is using the app right now.
sealed class AuthState {
  const AuthState();
}

/// Restoring a saved session at start-up.
class AuthLoading extends AuthState {
  const AuthLoading();
}

/// Browsing without an account (the default; the map never asks to sign in).
class AuthGuest extends AuthState {
  const AuthGuest();
}

class AuthAuthenticated extends AuthState {
  const AuthAuthenticated(this.identity);
  final AuthIdentity identity;
}

/// Null when no auth server is configured (`--dart-define=KRATOS_URL=` empty)
/// or on web (Kratos native flows refuse browser requests, see [AuthConfig.webSignIn]).
final authServiceProvider = Provider<AuthService?>((ref) {
  final url = AuthConfig.kratosUrl;
  if (url.isEmpty || (kIsWeb && !AuthConfig.webSignIn)) return null;
  return AuthService(baseUrl: url);
});

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final googleIdTokenSourceProvider = Provider<GoogleIdTokenSource>(
  (ref) => NativeGoogleIdTokenSource(),
);

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    Future.microtask(restore);
    return const AuthLoading();
  }

  AuthService? get _service => ref.read(authServiceProvider);
  TokenStore get _store => ref.read(tokenStoreProvider);

  bool get isAuthenticated => state is AuthAuthenticated;

  /// Loads the saved token and checks it with `/sessions/whoami`.
  Future<void> restore() async {
    final service = _service;
    final token = await _store.read();
    // A sign-in that finished meanwhile wins over the start-up restore.
    if (!ref.mounted || state is! AuthLoading) return;
    if (service == null || token == null || token.isEmpty) {
      state = const AuthGuest();
      return;
    }
    try {
      final identity = await service.whoAmI(token);
      if (!ref.mounted || state is! AuthLoading) return;
      if (identity == null) {
        await _store.clear(); // Revoked or expired.
        state = const AuthGuest();
      } else {
        state = AuthAuthenticated(identity);
      }
    } on Object {
      // Server unreachable: stay a guest for now but keep the token for later.
      if (ref.mounted && state is AuthLoading) state = const AuthGuest();
    }
  }

  /// Saves the session from a finished sign-in / sign-up step.
  Future<void> completeSignIn(AuthSignedIn result) async {
    await _store.write(result.sessionToken);
    if (ref.mounted) state = AuthAuthenticated(result.identity);
  }

  Future<void> logout() async {
    final token = await _store.read();
    if (token != null) await _service?.logout(token);
    await _store.clear();
    if (ref.mounted) state = const AuthGuest();
  }
}

/// Shows the sign-in sheet; resolves true when the user ended up signed in.
typedef AuthSheetPresenter = Future<bool> Function(
  BuildContext context,
  String reason,
);

/// Overridden by the UI layer (`auth_sheet.dart`) and by tests.
final authSheetPresenterProvider = Provider<AuthSheetPresenter>(
  (ref) =>
      (context, reason) async => false,
);

/// Runs [onAuthenticated] right away for signed-in users. Guests get the
/// sign-in sheet first; the action runs only if they finish signing in.
Future<void> requireAuth(
  BuildContext context,
  VoidCallback onAuthenticated, {
  String reason = 'Sign in to continue',
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(authControllerProvider) is AuthAuthenticated) {
    onAuthenticated();
    return;
  }
  final presenter = container.read(authSheetPresenterProvider);
  final signedIn = await presenter(context, reason);
  if (signedIn &&
      context.mounted &&
      container.read(authControllerProvider) is AuthAuthenticated) {
    onAuthenticated();
  }
}

/// Terms consent gate used by every sign-in button: if the box is ticked go on;
/// otherwise ask (Cancel / Agree). Agree ticks the box and continues.
Future<bool> ensureConsent({
  required bool accepted,
  required Future<bool?> Function() askUser,
  required VoidCallback markAccepted,
}) async {
  if (accepted) return true;
  final agreed = await askUser() ?? false;
  if (agreed) markAccepted();
  return agreed;
}
