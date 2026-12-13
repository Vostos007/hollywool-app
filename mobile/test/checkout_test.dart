import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/data/auth_controller.dart';
import 'package:hollywool/src/data/cart_controller.dart';
import 'package:hollywool/src/data/cart_repository.dart';
import 'package:hollywool/src/data/checkout_repository.dart';
import 'package:hollywool/src/models.dart';
import 'package:hollywool/src/ui/cart_screen.dart';
import 'package:hollywool/src/ui/checkout_screen.dart';
import 'package:hollywool/src/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

class _Tokens implements TokenSource {
  int lost = 0;

  @override
  Future<String?> accessToken() async => 'tok';

  @override
  Future<void> sessionLost() async => lost++;
}

http.Response _json(Object body, int status) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});

Json _money(int minor) => {'amountMinor': minor, 'currency': 'RUB'};

final _quoteJson = <String, dynamic>{
  'quoteId': 'q1',
  'lines': [
    {'variantId': 'v1', 'quantity': 2, 'price': _money(50000), 'total': _money(100000)},
  ],
  'itemsTotal': _money(100000),
  'discountTotal': _money(0),
  'deliveryOptions': [
    {'id': '2', 'service': 'store_pickup', 'name': 'Самовывоз', 'price': _money(0)},
  ],
  'paymentOptions': [
    {'id': '7', 'kind': 'card_online', 'name': 'Картой онлайн'},
  ],
  'total': _money(100000),
  'expiresAt': '2026-12-13T12:00:00Z',
};

/// Records order attempts; fails the first [failures] calls without an answer from the server.
class _FlakyRepo implements CheckoutRepository {
  _FlakyRepo(this.failures);

  int failures;
  final keys = <String>[];

  @override
  Future<Quote> quote({String? coupon}) async => Quote.fromJson(_quoteJson);

  @override
  Future<Order> createOrder({
    required Quote quote,
    required String deliveryId,
    required String paymentId,
    required Recipient recipient,
    String? comment,
    required String idempotencyKey,
  }) async {
    keys.add(idempotencyKey);
    if (failures-- > 0) throw const SocketException('offline');
    return Order(id: '1', number: '71100H_', status: OrderStatus.awaitingPayment, total: const Money(100000));
  }

  @override
  Future<(List<Order>, String?)> orders({String? cursor}) async => (<Order>[], null);

  @override
  Future<Order> order(String id) => throw UnimplementedError();
}

Widget _app(Widget home) => MaterialApp(theme: buildTheme(), home: home);

/// A phone-height screen tall enough for the whole checkout form.
void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 3600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<CartController> _demoCart({bool checkoutOn = true}) async {
  final catalog = demoRepository();
  final carts = LocalCartRepository(catalog, store: MemoryStore());
  final cart = CartController(
    carts,
    checkout: DemoCheckoutRepository(carts, store: MemoryStore()),
    checkoutOn: () => checkoutOn,
  );
  final product = await catalog.product('p-0001');
  await cart.add(product.variants.firstWhere((v) => v.stock.available), 2);
  return cart;
}

void main() {
  test('phone check matches what the server accepts', () {
    for (final ok in ['+7 900 123-45-67', '89001234567', '9001234567', '+7 (812) 123-45-67', '7 900 1234567']) {
      expect(isRussianPhone(ok), isTrue, reason: ok);
    }
    for (final bad in ['', '12345', '+7 900 123', '8123456789', 'телефон']) {
      expect(isRussianPhone(bad), isFalse, reason: bad);
    }
  });

  group('ApiCheckoutRepository', () {
    test('quote, order with Idempotency-Key and the payment page', () async {
      final seen = <http.Request>[];
      final repo = ApiCheckoutRepository(
        'https://bff.example.invalid',
        tokens: _Tokens(),
        client: MockClient((req) async {
          seen.add(req);
          if (req.url.path == '/v1/checkout/quote') return _json(_quoteJson, 200);
          return _json({
            'order': {'id': '15', 'number': '15H_', 'status': 'awaiting_payment', 'total': _money(100000)},
            'paymentAction': {
              'kind': 'open_url',
              'url': 'https://shop.example.invalid/personal/order/payment/?ORDER_ID=15',
            },
          }, 201);
        }),
      );
      final q = await repo.quote();
      expect(q.id, 'q1');
      expect(q.deliveryOptions.single.name, 'Самовывоз');
      final o = await repo.createOrder(
        quote: q,
        deliveryId: '2',
        paymentId: '7',
        recipient: const Recipient(name: 'Анна', phone: '+79001234567'),
        idempotencyKey: 'k-1',
      );
      expect(o.status, OrderStatus.awaitingPayment);
      expect(o.paymentUrl, contains('ORDER_ID=15'));
      final post = seen.last;
      expect(post.headers['Idempotency-Key'], 'k-1');
      expect(post.headers['Authorization'], 'Bearer tok');
      final body = jsonDecode(post.body) as Json;
      expect(body['quoteId'], 'q1');
      expect((body['recipient'] as Json)['phone'], '+79001234567');
      expect(body.containsKey('comment'), isFalse);
    });

    test('a changed cart asks for a new quote and shows the shop reasons', () async {
      final repo = ApiCheckoutRepository(
        'https://bff.example.invalid',
        tokens: _Tokens(),
        client: MockClient(
          (_) async => _json({
            'code': 'checkout.quote_stale',
            'title': 'stale',
            'problems': [
              {'code': 'stock', 'message': 'Кид мохер 03: осталось 1'},
            ],
          }, 409),
        ),
      );
      final e = await repo.quote().then<Object?>((_) => null, onError: (Object e) => e);
      expect(e, isA<CheckoutException>());
      e as CheckoutException;
      expect(e.requote, isTrue);
      expect(e.problems, ['Кид мохер 03: осталось 1']);
    });

    test('401 forgets the session', () async {
      final tokens = _Tokens();
      final repo = ApiCheckoutRepository(
        'https://bff.example.invalid',
        tokens: tokens,
        client: MockClient((_) async => http.Response('{}', 401)),
      );
      await expectLater(repo.orders(), throwsA(isA<CheckoutException>()));
      expect(tokens.lost, 1);
    });

    test('new keys are distinct UUID v4', () {
      final a = newIdempotencyKey(), b = newIdempotencyKey();
      expect(a, isNot(b));
      expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(a), isTrue);
    });
  });

  testWidgets('cart → checkout → order → my orders (demo build)', (tester) async {
    _tall(tester);
    final cart = await _demoCart();
    await tester.pumpWidget(_app(CartScreen(cart: cart)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('checkout')));
    await tester.pumpAndSettle();
    expect(find.byType(CheckoutScreen), findsOneWidget);
    expect(find.byKey(const Key('delivery-2')), findsOneWidget);

    // Recipient is required.
    await tester.tap(find.byKey(const Key('place-order')));
    await tester.pumpAndSettle();
    expect(find.text('Как к вам обращаться?'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('recipient-name')), 'Анна Петрова');
    await tester.enterText(find.byKey(const Key('recipient-phone')), '8 900 123-45-67');
    await tester.tap(find.byKey(const Key('place-order')));
    await tester.pumpAndSettle();

    expect(find.byType(OrderDoneScreen), findsOneWidget);
    expect(find.textContaining('Д-1001'), findsOneWidget);
    expect(cart.cart.lines, isEmpty);

    await tester.tap(find.byKey(const Key('to-orders')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('order-1001')), findsOneWidget);
    await tester.tap(find.byKey(const Key('order-1001')));
    await tester.pumpAndSettle();
    expect(find.byType(OrderScreen), findsOneWidget);
    expect(find.textContaining('× 2'), findsOneWidget);
  });

  testWidgets('checkout switched off remotely: the cart says it is coming', (tester) async {
    _tall(tester);
    final cart = await _demoCart(checkoutOn: false);
    await tester.pumpWidget(_app(CartScreen(cart: cart)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkout')));
    await tester.pumpAndSettle();
    expect(find.byType(CheckoutScreen), findsNothing);
    expect(find.textContaining('скоро появится'), findsOneWidget);
  });

  testWidgets('a retry after a lost connection reuses the key: no second order', (tester) async {
    _tall(tester);
    final repo = _FlakyRepo(1);
    final cart = CartController(LocalCartRepository(demoRepository(), store: MemoryStore()), checkout: repo);
    await tester.pumpWidget(_app(CheckoutScreen(cart: cart, store: MemoryStore())));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('recipient-name')), 'Анна');
    await tester.enterText(find.byKey(const Key('recipient-phone')), '+79001234567');

    await tester.tap(find.byKey(const Key('place-order')));
    await tester.pumpAndSettle();
    expect(find.textContaining('второй заказ не появится'), findsOneWidget);

    await tester.tap(find.byKey(const Key('place-order')));
    await tester.pumpAndSettle();
    expect(repo.keys, hasLength(2));
    expect(repo.keys[0], repo.keys[1]);
    expect(find.byType(OrderDoneScreen), findsOneWidget);
    expect(find.byKey(const Key('pay')), findsNothing, reason: 'no payment URL in this fake order');
  });
}
