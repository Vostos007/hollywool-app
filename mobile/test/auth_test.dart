import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/data/auth_controller.dart';
import 'package:hollywool/src/data/auth_repository.dart';
import 'package:hollywool/src/data/cart_controller.dart';
import 'package:hollywool/src/data/cart_repository.dart';
import 'package:hollywool/src/ui/cart_screen.dart';
import 'package:hollywool/src/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Counts refresh calls; [failRefresh] simulates a revoked session.
class FakeAuth implements AuthRepository {
  int refreshes = 0;
  bool failRefresh = false;
  bool offline = false;
  String? lastCartId;

  AuthTokens _t(String tag, {Duration ttl = const Duration(minutes: 15)}) =>
      AuthTokens(access: 'a-$tag', refresh: 'r-$tag', expiresAt: DateTime.now().add(ttl));

  @override
  Future<OtpChallenge> requestCode(String email) async =>
      const OtpChallenge(id: 'c1', resendAfter: Duration(seconds: 60), codeLength: 6);

  @override
  Future<AuthTokens> verify(String challengeId, String code, {String? cartId}) async {
    lastCartId = cartId;
    if (code != '654321') throw const AuthException('auth.code_invalid', 'Неверный код');
    return _t('1', ttl: Duration.zero); // already expired: the next call must refresh
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    refreshes++;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (offline) throw Exception('no network');
    if (failRefresh) throw const AuthException('auth.session_invalid', 'Сессия истекла');
    return _t('${refreshes + 1}');
  }

  @override
  Future<void> logout(String accessToken) async {}

  @override
  Future<Customer> me(String accessToken) async => const Customer(id: 'x', email: 'a@example.com');
}

void main() {
  test('sign-in saves the session, parallel calls share one refresh, a refused refresh signs out', () async {
    final repo = FakeAuth();
    final store = MemoryStore();
    final auth = AuthController(repo, store: store, guestCartId: () async => 'guest-1');
    const ch = OtpChallenge(id: 'c1', resendAfter: Duration(seconds: 60), codeLength: 6);

    await expectLater(auth.verify(ch, 'A@Example.com', '000000'), throwsA(isA<AuthException>()));
    expect(auth.signedIn, isFalse);

    await auth.verify(ch, ' A@Example.com ', '654321');
    expect(auth.signedIn, isTrue);
    expect(auth.email, 'a@example.com');
    expect(repo.lastCartId, 'guest-1');
    expect(store.values['auth.refresh'], 'r-1');

    final tokens = await Future.wait([auth.accessToken(), auth.accessToken(), auth.accessToken()]);
    expect(tokens.toSet(), {'a-2'});
    expect(repo.refreshes, 1);

    // App restart: the saved refresh token brings the session back.
    final again = AuthController(repo, store: store);
    await again.restore();
    expect(again.signedIn, isTrue);
    expect(again.email, 'a@example.com');

    // Revoked elsewhere: the next refresh signs out and forgets the token.
    repo.failRefresh = true;
    final expired = AuthController(repo, store: store);
    await expired.restore();
    expect(expired.signedIn, isFalse);
    expect(store.values.containsKey('auth.refresh'), isFalse);
  });

  test('sign-out works offline with an expired access token', () async {
    final repo = FakeAuth();
    final store = MemoryStore();
    final auth = AuthController(repo, store: store);
    await auth.verify(const OtpChallenge(id: 'c', resendAfter: Duration.zero, codeLength: 6), 'a@b.ru', '654321');
    repo.offline = true; // the access token from verify is already expired, so logout must refresh first
    await auth.logout();
    expect(auth.signedIn, isFalse);
    expect(store.values.containsKey('auth.refresh'), isFalse);
  });

  test('ApiAuthRepository turns problem codes into messages and reads Retry-After', () async {
    final repo = ApiAuthRepository(
      'https://bff.test',
      client: MockClient((req) async {
        expect(req.url.path, '/v1/auth/otp/request');
        return http.Response(
          jsonEncode({'type': 'about:blank', 'title': 'Too Many Requests', 'status': 429, 'code': 'auth.too_soon'}),
          429,
          headers: {'content-type': 'application/problem+json', 'retry-after': '42'},
        );
      }),
    );
    try {
      await repo.requestCode('a@example.com');
      fail('no error');
    } on AuthException catch (e) {
      expect(e.message, contains('через минуту'));
      expect(e.retryAfter, const Duration(seconds: 42));
    }
  });

  test('signed-in cart calls carry the bearer and drop the guest id', () async {
    final repo = FakeAuth();
    final auth = AuthController(repo, store: MemoryStore());
    await auth.verify(const OtpChallenge(id: 'c', resendAfter: Duration.zero, codeLength: 6), 'a@b.ru', '654321');
    final store = MemoryStore()..values['cart.id'] = '11111111-1111-4111-8111-111111111111';
    final seen = <Map<String, String>>[];
    final carts = ApiCartRepository(
      'https://bff.test',
      store: store,
      tokens: auth,
      client: MockClient((req) async {
        seen.add(req.headers);
        return http.Response(
          jsonEncode({
            'id': '22222222-2222-4222-8222-222222222222',
            'lines': <Object>[],
            'estimate': {'amountMinor': 0, 'currency': 'RUB'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await carts.get();
    expect(seen.single['Authorization'], 'Bearer a-2');
    expect(seen.single.containsKey('X-Cart-Id'), isFalse);
    expect(store.values.containsKey('cart.id'), isFalse);
  });

  testWidgets('checkout asks to sign in; demo code signs in and the header shows the account', (tester) async {
    final catalog = demoRepository();
    final auth = AuthController(DemoAuthRepository(), store: MemoryStore());
    final cart = CartController(LocalCartRepository(catalog, store: MemoryStore()), auth: auth);
    final p = await catalog.product('p-0001');
    await cart.add(p.variants.firstWhere((v) => v.stock.available), 1);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: CartScreen(cart: cart),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('checkout')));
    await tester.pumpAndSettle();
    expect(find.text('Чтобы оформить заказ, войдите'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('login-email')), 'Knitter@Example.com');
    await tester.tap(find.byKey(const Key('login-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining(DemoAuthRepository.code), findsOneWidget);

    await tester.enterText(find.byKey(const Key('login-code')), '000000');
    await tester.pumpAndSettle();
    expect(find.text('Неверный код'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('login-code')), DemoAuthRepository.code);
    await tester.pumpAndSettle();
    expect(auth.signedIn, isTrue);
    expect(auth.email, 'knitter@example.com');
    expect(find.byType(CartScreen), findsOneWidget);
    expect(find.textContaining('следующих сборок'), findsOneWidget);
  });
}
