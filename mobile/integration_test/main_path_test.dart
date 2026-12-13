// End-to-end test of the main customer path on a real Android emulator (CI: workflow mobile-e2e).
// Runs the real app in demo mode (bundled synthetic catalog, demo sign-in code shown on screen):
// catalog -> product -> add to cart -> cart -> checkout -> sign-in by e-mail code -> checkout form
// -> order confirmation -> my orders.
import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/main.dart' as app;
import 'package:hollywool/src/data/auth_repository.dart';
import 'package:hollywool/src/ui/cart_screen.dart';
import 'package:hollywool/src/ui/checkout_screen.dart';
import 'package:hollywool/src/ui/product_tile.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// pumpAndSettle with a cap: the catalog may keep a progress indicator spinning while it loads.
Future<void> settle(WidgetTester tester, [Duration timeout = const Duration(seconds: 10)]) async {
  try {
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, timeout);
  } on FlutterError {
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Waits until [finder] shows up (network-free, but the first frame of a real app is slower than in widget tests).
Future<void> waitFor(WidgetTester tester, Finder finder, {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Not found within $timeout: $finder');
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('main path: catalog -> cart -> sign-in -> order', (tester) async {
    app.main();
    await waitFor(tester, find.byType(ProductTileCard));
    await settle(tester);

    // Catalog -> product card.
    await tester.tap(find.byType(ProductTileCard).first);
    await waitFor(tester, find.byKey(const Key('add-to-cart')));
    await settle(tester);

    // Add the selected color to the cart.
    await tester.tap(find.byKey(const Key('add-to-cart')));
    await waitFor(tester, find.textContaining('Добавлено в корзину'));

    // Open the cart.
    await tester.tap(find.byKey(const Key('cart')).first);
    await waitFor(tester, find.byType(CartScreen));
    await settle(tester);
    expect(find.byKey(const Key('cart-total')), findsOneWidget);

    // Checkout asks to sign in.
    await tester.tap(find.byKey(const Key('checkout')));
    await waitFor(tester, find.byKey(const Key('login-email')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('login-email')), 'e2e@example.com');
    await tester.tap(find.byKey(const Key('login-send')));
    await waitFor(tester, find.byKey(const Key('login-code')));
    await settle(tester);

    // Demo build: the code is shown on screen; six digits submit the form.
    await tester.enterText(find.byKey(const Key('login-code')), DemoAuthRepository.code);
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (find.byKey(const Key('login-code')).evaluate().isNotEmpty) {
      if (DateTime.now().isAfter(end)) fail('Sign-in screen did not close');
      await tester.pump(const Duration(milliseconds: 250));
    }
    await settle(tester);

    // Signed in: checkout continues right away (demo build: pickup, pay on receipt, nothing is sent).
    await waitFor(tester, find.byType(CheckoutScreen));
    await waitFor(tester, find.byKey(const Key('place-order')));
    await settle(tester);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byKey(const Key('recipient-name')), 200, scrollable: list);
    await tester.enterText(find.byKey(const Key('recipient-name')), 'Анна Петрова');
    await tester.scrollUntilVisible(find.byKey(const Key('recipient-phone')), 200, scrollable: list);
    await tester.enterText(find.byKey(const Key('recipient-phone')), '+7 900 123-45-67');
    await settle(tester);
    await tester.tap(find.byKey(const Key('place-order')));

    // Order confirmation, then the order is in "my orders".
    await waitFor(tester, find.byKey(const Key('order-number')));
    expect(find.byType(OrderDoneScreen), findsOneWidget);
    await settle(tester);
    await tester.tap(find.byKey(const Key('to-orders')));
    await waitFor(tester, find.byType(OrdersScreen));
    await waitFor(tester, find.textContaining('Заказ №'));
  });
}
