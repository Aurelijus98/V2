import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_sign_in/google_sign_in.dart';

import '../auth_config.dart';

/// A Google id_token plus the raw nonce that was given to Google.
class GoogleIdToken {
  const GoogleIdToken(this.idToken, this.nonce);
  final String idToken;
  final String nonce;
}

/// Source of Google id_tokens (swappable in tests).
abstract interface class GoogleIdTokenSource {
  bool get isAvailable;

  /// Null when the user cancelled.
  Future<GoogleIdToken?> signIn();
}

/// Native Google sign-in (Android Credential Manager / iOS) via google_sign_in 7.
/// Requires `--dart-define=GOOGLE_SERVER_CLIENT_ID=<web client id>` and, on
/// Android, an "Android" OAuth client for this package + signing SHA-1.
class NativeGoogleIdTokenSource implements GoogleIdTokenSource {
  NativeGoogleIdTokenSource({String? serverClientId})
    : _serverClientId = serverClientId ?? AuthConfig.googleServerClientId;

  final String _serverClientId;
  Future<void>? _init;
  late final String _nonce = _randomNonce();

  @override
  bool get isAvailable =>
      !kIsWeb &&
      _serverClientId.isNotEmpty &&
      GoogleSignIn.instance.supportsAuthenticate();

  @override
  Future<GoogleIdToken?> signIn() async {
    // google_sign_in 7 allows initialize() once per app run, so the nonce is
    // per run. Kratos checks that the token's nonce equals the one we submit.
    _init ??= GoogleSignIn.instance.initialize(
      serverClientId: _serverClientId,
      nonce: _nonce,
    );
    await _init;
    try {
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) return null;
      return GoogleIdToken(idToken, _nonce);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  static String _randomNonce() {
    final r = Random.secure();
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(32, (_) => chars[r.nextInt(chars.length)]).join();
  }
}
