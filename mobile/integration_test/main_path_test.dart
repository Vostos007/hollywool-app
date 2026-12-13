// End-to-end test of the main customer path on a real Android emulator (CI: workflow mobile-e2e).
// Runs the real app in demo mode (bundled synthetic catalog, demo sign-in code shown on screen):
// catalog -> product -> add to cart -> cart -> checkout -> sign-in by e-mail code -> back in the cart.
// When checkout ships, extend the path to the order confirmation.
import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/main.dart' as app;
import 'package:hollywool/src/data/auth_repository.dart';
import 'package:hollywool/src/ui/cart_screen.dart';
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

  testWidgets('main path: catalog -> cart -> sign-in', (tester) async {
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

    // Back in the cart, signed in, the cart is still there.
    expect(find.byType(CartScreen), findsOneWidget);
    expect(find.byKey(const Key('cart-total')), findsOneWidget);
  });
}
