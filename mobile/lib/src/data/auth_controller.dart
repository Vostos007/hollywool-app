import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'auth_repository.dart';
import 'cart_repository.dart';

/// The refresh token lives in the platform keystore (Keychain / Android Keystore), not in prefs.
class SecureStore implements KeyValueStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String? value) =>
      value == null ? _storage.delete(key: key) : _storage.write(key: key, value: value);
}

/// What the cart and checkout need from the session.
abstract interface class TokenSource {
  /// A fresh access token, or null for a guest.
  Future<String?> accessToken();

  /// The server refused the token: forget the session.
  Future<void> sessionLost();
}

/// App-wide sign-in state. Access tokens live 15 minutes and are refreshed on demand.
class AuthController extends ChangeNotifier implements TokenSource {
  AuthController(this._repo, {KeyValueStore? store, this.guestCartId}) : _store = store ?? SecureStore();

  static const _refreshKey = 'auth.refresh';
  static const _emailKey = 'auth.email';

  final AuthRepository _repo;
  final KeyValueStore _store;

  /// Guest cart to merge into the customer's cart at sign-in.
  final Future<String?> Function()? guestCartId;

  AuthTokens? _tokens;
  String? email;
  Future<AuthTokens?>? _refreshing;

  bool get signedIn => _tokens != null;

  Future<void> _save(AuthTokens t, String? mail) async {
    _tokens = t;
    email = mail ?? email;
    await _store.write(_refreshKey, t.refresh);
    if (mail != null) await _store.write(_emailKey, mail);
  }

  Future<void> _forget() async {
    _tokens = null;
    email = null;
    await _store.write(_refreshKey, null);
    await _store.write(_emailKey, null);
  }

  /// At app start: resume the saved session. Offline keeps it; a refused token signs out.
  Future<void> restore() async {
    final refresh = await _store.read(_refreshKey);
    if (refresh == null) return;
    email = await _store.read(_emailKey);
    try {
      await _save(await _repo.refresh(refresh), null);
    } on AuthException {
      await _forget();
    } catch (_) {
      // No network: stay signed in with an expired access token; the next call refreshes.
      _tokens = AuthTokens(access: '', refresh: refresh, expiresAt: DateTime(2000));
    }
    notifyListeners();
  }

  Future<OtpChallenge> requestCode(String mail) => _repo.requestCode(mail);

  Future<AuthTokens> verify(OtpChallenge challenge, String mail, String code) async {
    final cart = await guestCartId?.call();
    final t = await _repo.verify(challenge.id, code.trim(), cartId: cart == 'local' ? null : cart);
    await _save(t, mail.trim().toLowerCase());
    notifyListeners();
    return t;
  }

  @override
  Future<String?> accessToken() async {
    final t = _tokens;
    if (t == null) return null;
    if (t.access.isNotEmpty && t.expiresAt.isAfter(DateTime.now().add(const Duration(seconds: 30)))) return t.access;
    // One refresh at a time: parallel requests wait for the same new token.
    final fresh = await (_refreshing ??= _refresh(t.refresh).whenComplete(() => _refreshing = null));
    return fresh?.access;
  }

  Future<AuthTokens?> _refresh(String refresh) async {
    try {
      final t = await _repo.refresh(refresh);
      await _save(t, null);
      return t;
    } on AuthException {
      await _forget();
      notifyListeners();
      return null;
    }
  }

  @override
  Future<void> sessionLost() async {
    if (_tokens == null) return;
    await _forget();
    notifyListeners();
  }

  /// Signs out on the phone in any case (offline, expired session); tells the server when it can.
  Future<void> logout() async {
    try {
      final t = await accessToken();
      if (t != null) await _repo.logout(t);
    } catch (_) {
      // Offline or the server refused: the local session is forgotten anyway.
    } finally {
      await _forget();
      notifyListeners();
    }
  }
}
