import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/data/cart_controller.dart';
import 'package:hollywool/src/data/cart_repository.dart';
import 'package:hollywool/src/models.dart';
import 'package:hollywool/src/ui/cart_screen.dart';
import 'package:hollywool/src/ui/product_screen.dart';
import 'package:hollywool/src/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  group('LocalCartRepository', () {
    test('adds, sums, caps, changes and removes lines, and survives a restart', () async {
      final catalog = demoRepository();
      final store = MemoryStore();
      final p = await catalog.product('p-0001');
      final a = p.variants.firstWhere((v) => v.stock.available);
      final b = p.variants.where((v) => v.stock.available).elementAt(1);
      var repo = LocalCartRepository(catalog, store: store);

      var cart = await repo.add(a, 2);
      cart = await repo.add(b, 1);
      cart = await repo.add(a, 3);
      expect(cart.lines.map((l) => l.variant.id), [a.id, b.id]);
      expect(cart.quantityOf(a.id), 5);
      expect(cart.estimate.amountMinor, a.price.current.amountMinor * 5 + b.price.current.amountMinor);

      repo = LocalCartRepository(catalog, store: store); // app restarted
      cart = await repo.get();
      expect(cart.itemCount, 6);

      cart = await repo.setQuantity(a.id, 1);
      cart = await repo.remove(b.id);
      expect(cart.lines.single.quantity, 1);
      cart = await repo.add(a, 5000);
      expect(cart.lines.single.quantity, LocalCartRepository.maxQuantity);
      expect(cart.lines.single.problem, CartProblem.notEnoughStock); // over the per-order limit
      expect(cart.estimate.amountMinor, 0);
    });
  });

  group('ApiCartRepository', () {
    test('keeps the cart id the server issues and sends it back', () async {
      final seen = <String?>[];
      final client = MockClient((req) async {
        seen.add(req.headers['X-Cart-Id']);
        final line = {
          'variant': {
            'id': 'v-1',
            'productId': 'p-1',
            'price': {
              'current': {'amountMinor': 50000, 'currency': 'RUB'},
            },
            'stock': {'level': 'in_stock'},
          },
          'quantity': 2,
          'services': <String>[],
          'lineEstimate': {'amountMinor': 100000, 'currency': 'RUB'},
          'problem': null,
        };
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'id': 'cart-1',
              'lines': req.method == 'GET' && seen.length == 1 ? <Object>[] : [line],
              'estimate': {'amountMinor': 100000, 'currency': 'RUB'},
            }),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final repo = ApiCartRepository('https://bff.example.invalid', client: client, store: MemoryStore());
      const v = Variant(
        id: 'v-1',
        productId: 'p-1',
        price: PriceInfo(current: Money(50000)),
        stock: StockInfo(level: StockLevel.inStock),
      );
      expect((await repo.get()).lines, isEmpty);
      final cart = await repo.add(v, 2);
      expect(cart.itemCount, 2);
      await repo.get();
      expect(seen, [null, null, 'cart-1']);
    });

    test('turns a problem response into an error with its detail', () async {
      final client = MockClient(
        (_) async =>
            http.Response(jsonEncode({'title': 'Not Found', 'status': 404, 'detail': 'variant not found: v-x'}), 404),
      );
      final repo = ApiCartRepository('https://bff.example.invalid', client: client, store: MemoryStore());
      const v = Variant(
        id: 'v-x',
        productId: 'p',
        price: PriceInfo(current: Money(1)),
        stock: StockInfo(level: StockLevel.inStock),
      );
      expect(() => repo.add(v, 1), throwsA(predicate((e) => '$e'.contains('variant not found'))));
    });
  });

  testWidgets('add a color from the product card, then change it in the cart', (tester) async {
    final catalog = demoRepository();
    final cart = CartController(LocalCartRepository(catalog, store: MemoryStore()));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: ProductScreen(repository: catalog, productId: 'p-0001', cart: cart),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-to-cart')));
    await tester.pumpAndSettle();
    expect(cart.cart.itemCount, 1);
    expect(find.textContaining('Добавлено в корзину'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cart')));
    await tester.pumpAndSettle();
    expect(find.byType(CartScreen), findsOneWidget);
    final unit = cart.cart.lines.single.variant.price.current;
    expect(find.byKey(const Key('cart-total')), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add).last);
    await tester.pumpAndSettle();
    expect(cart.cart.itemCount, 2);
    expect(cart.cart.estimate.amountMinor, unit.amountMinor * 2);
    await tester.tap(find.byTooltip('Убрать из корзины'));
    await tester.pumpAndSettle();
    expect(find.text('В корзине пока пусто'), findsOneWidget);
  });
}
