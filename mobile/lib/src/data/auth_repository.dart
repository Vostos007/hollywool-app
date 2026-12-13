import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'catalog_repository.dart';

/// A login code was sent; the app shows a code field with [codeLength] digits.
class OtpChallenge {
  const OtpChallenge({required this.id, required this.resendAfter, required this.codeLength, this.demoCode});

  final String id;
  final Duration resendAfter;
  final int codeLength;

  /// Demo builds only: there is no mail, so the screen shows the code.
  final String? demoCode;
}

class AuthTokens {
  const AuthTokens({required this.access, required this.refresh, required this.expiresAt, this.isNewCustomer = false});

  final String access;
  final String refresh;
  final DateTime expiresAt;
  final bool isNewCustomer;
}

class Customer {
  const Customer({required this.id, this.email, this.name});

  final String id;
  final String? email;
  final String? name;
}

/// A refused sign-in step with a message for the customer (wrong code, too many attempts...).
class AuthException implements Exception {
  const AuthException(this.code, this.message, {this.retryAfter});

  final String code;
  final String message;
  final Duration? retryAfter;

  /// The session is gone (expired, revoked, signed out elsewhere): sign in again.
  bool get sessionLost => code == 'auth.session_invalid';

  @override
  String toString() => message;
}

/// Sign-in by a one-time e-mail code (contract /v1/auth/*).
abstract interface class AuthRepository {
  Future<OtpChallenge> requestCode(String email);

  Future<AuthTokens> verify(String challengeId, String code, {String? cartId});

  Future<AuthTokens> refresh(String refreshToken);

  Future<void> logout(String accessToken);

  Future<Customer> me(String accessToken);
}

/// Messages for the codes the BFF returns; anything else gets a generic text.
const _messages = {
  'auth.email_invalid': 'Проверьте адрес почты',
  'auth.too_soon': 'Код уже отправлен, новый можно запросить через минуту',
  'auth.too_many_codes': 'Слишком много кодов. Попробуйте через час',
  'auth.mail_failed': 'Не получилось отправить письмо. Попробуйте ещё раз',
  'auth.code_invalid': 'Неверный код',
  'auth.code_expired': 'Код устарел. Запросите новый',
  'auth.too_many_attempts': 'Слишком много попыток. Запросите новый код',
  'auth.account_unavailable': 'С этой почтой войти в приложение нельзя. Напишите нам',
  'auth.session_invalid': 'Сессия истекла, войдите снова',
  'auth.unavailable': 'Вход временно недоступен',
};

class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(String baseUrl, {http.Client? client})
    : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
      _client = client ?? http.Client();

  final Uri _base;
  final http.Client _client;

  Future<Json?> _post(String path, {Object? body, String? bearer, String method = 'POST'}) async {
    final req = http.Request(method, _base.resolve(path))
      ..headers.addAll({
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        if (bearer != null) 'Authorization': 'Bearer $bearer',
      });
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 20)));
    if (res.statusCode == 204) return null;
    final json = res.bodyBytes.isEmpty ? <String, Object?>{} : jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
    final code = json['code'] as String?;
    if (code != null && code.startsWith('auth.')) {
      final retry = int.tryParse(res.headers['retry-after'] ?? '');
      throw AuthException(
        code,
        _messages[code] ?? 'Не получилось войти',
        retryAfter: retry == null ? null : Duration(seconds: retry),
      );
    }
    throw ApiException(res.statusCode, (json['detail'] as String?) ?? (json['title'] as String?) ?? '');
  }

  AuthTokens _tokens(Json j) => AuthTokens(
    access: j['accessToken'] as String,
    refresh: j['refreshToken'] as String,
    expiresAt: DateTime.now().add(Duration(seconds: (j['expiresInSec'] as num).toInt())),
    isNewCustomer: j['isNewCustomer'] as bool? ?? false,
  );

  @override
  Future<OtpChallenge> requestCode(String email) async {
    final j = (await _post('v1/auth/otp/request', body: {'email': email.trim()}))!;
    return OtpChallenge(
      id: j['challengeId'] as String,
      resendAfter: Duration(seconds: (j['resendAfterSec'] as num).toInt()),
      codeLength: (j['codeLength'] as num).toInt(),
    );
  }

  @override
  Future<AuthTokens> verify(String challengeId, String code, {String? cartId}) async => _tokens(
    (await _post('v1/auth/otp/verify', body: {'challengeId': challengeId, 'code': code, 'cartId': ?cartId}))!,
  );

  @override
  Future<AuthTokens> refresh(String refreshToken) async =>
      _tokens((await _post('v1/auth/refresh', body: {'refreshToken': refreshToken}))!);

  @override
  Future<void> logout(String accessToken) => _post('v1/auth/logout', bearer: accessToken);

  @override
  Future<Customer> me(String accessToken) async {
    final j = (await _post('v1/me', bearer: accessToken, method: 'GET'))!;
    return Customer(id: j['id'] as String, email: j['email'] as String?, name: j['name'] as String?);
  }
}

/// Builds without a server: no mail is sent, the code is shown on screen. Nothing leaves the phone.
class DemoAuthRepository implements AuthRepository {
  static const code = '123456';
  String? _email;
  String? _pending;

  @override
  Future<OtpChallenge> requestCode(String email) async {
    final e = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      throw const AuthException('auth.email_invalid', 'Проверьте адрес почты');
    }
    _pending = e;
    return const OtpChallenge(id: 'demo', resendAfter: Duration(seconds: 60), codeLength: 6, demoCode: code);
  }

  @override
  Future<AuthTokens> verify(String challengeId, String code, {String? cartId}) async {
    if (code != DemoAuthRepository.code || _pending == null) {
      throw const AuthException('auth.code_invalid', 'Неверный код');
    }
    _email = _pending;
    return AuthTokens(access: 'demo:$_email', refresh: 'demo:$_email', expiresAt: DateTime(2100));
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    if (!refreshToken.startsWith('demo:')) throw const AuthException('auth.session_invalid', 'Войдите снова');
    _email = refreshToken.substring(5);
    return AuthTokens(access: refreshToken, refresh: refreshToken, expiresAt: DateTime(2100));
  }

  @override
  Future<void> logout(String accessToken) async => _email = null;

  @override
  Future<Customer> me(String accessToken) async => Customer(id: 'demo', email: _email ?? accessToken.substring(5));
}
