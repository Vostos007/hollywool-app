import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/models.dart';
import 'package:hollywool/src/ui/catalog_screen.dart';
import 'package:hollywool/src/ui/product_screen.dart';
import 'package:hollywool/src/ui/product_tile.dart';
import 'package:hollywool/src/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Widget _app(Widget home) => MaterialApp(theme: buildTheme(), home: home);

void main() {
  testWidgets('catalog shows tiles and filters by section', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(CatalogScreen(repository: demoRepository())));
    await tester.pumpAndSettle();
    expect(find.byType(ProductTileCard), findsWidgets);
    expect(find.textContaining('Товаров: 48'), findsOneWidget);

    await tester.tap(find.text('Инструменты'));
    await tester.pumpAndSettle();
    expect(find.text('Спицы'), findsWidgets);
    expect(find.textContaining('Товаров: 6'), findsOneWidget);
  });

  testWidgets('search finds a color by number', (tester) async {
    await tester.pumpWidget(_app(CatalogScreen(repository: demoRepository())));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search')), 'zzzzqqq');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ничего не нашлось'), findsOneWidget);
  });

  testWidgets('product palette: collapsed, expand, search by number, select', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final repo = demoRepository();
    final products = (demoCatalogJson()['products'] as List).cast<Json>().map((r) => r['product'] as Json);
    final big = products.firstWhere((p) => (p['variants'] as List).length > 40);
    final id = big['id'] as String;
    final product = await repo.product(id);

    await tester.pumpWidget(_app(ProductScreen(repository: repo, productId: id)));
    await tester.pumpAndSettle();

    Finder swatches() => find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('swatch-'),
    );
    expect(swatches(), findsNWidgets(12));

    await tester.scrollUntilVisible(
      find.byKey(const Key('palette-expand')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    tester.widget<TextButton>(find.byKey(const Key('palette-expand'))).onPressed!();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('palette-expand')), findsNothing);

    final target = product.variants[20];
    await tester.scrollUntilVisible(
      find.byKey(const Key('palette-search')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byKey(const Key('palette-search')), target.swatch!.number!);
    await tester.pumpAndSettle();
    expect(find.byKey(Key('swatch-${target.id}')), findsOneWidget);

    await tester.tap(find.byKey(Key('swatch-${target.id}')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('selected-variant')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    final selected = tester.widget<Text>(find.byKey(const Key('selected-variant')));
    expect(selected.data, startsWith(target.swatch!.label));
  });
}
