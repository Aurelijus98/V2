import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the Kratos session token (`X-Session-Token`) lives between app starts.
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> clear();
}

/// Android Keystore / iOS Keychain / encrypted web storage.
class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const String _key = 'veromaps.kratos.session_token';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } catch (_) {
      return null; // Corrupt/unavailable storage behaves like "signed out".
    }
  }

  @override
  Future<void> write(String token) => _storage.write(key: _key, value: token);

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
  }
}

/// In-memory store for tests.
class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([this.token]);
  String? token;
  int writes = 0;

  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String t) async {
    writes++;
    token = t;
  }

  @override
  Future<void> clear() async => token = null;
}
