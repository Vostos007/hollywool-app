import 'package:flutter_test/flutter_test.dart';
import 'package:hollywool/src/data/catalog_repository.dart';
import 'package:hollywool/src/models.dart';

import 'helpers.dart';

void main() {
  final repo = demoRepository();
  final raw = (demoCatalogJson()['products'] as List).cast<Json>();

  test('sections come from the fixture', () async {
    final s = await repo.sections();
    expect(s.map((e) => e.slug), ['pryazha', 'instrumenty', 'aksessuary']);
  });

  test('pagination walks every product once', () async {
    final seen = <String>[];
    String? cursor;
    do {
      final page = await repo.products(const CatalogQuery(sort: SortOrder.name), cursor: cursor, limit: 10);
      seen.addAll(page.items.map((t) => t.id));
      cursor = page.nextCursor;
    } while (cursor != null);
    expect(seen.toSet().length, raw.length);
    expect(seen.length, raw.length);
  });

  test('section and facet filters, facet ignores its own filter', () async {
    final yarn = await repo.products(const CatalogQuery(section: 'pryazha'), limit: 100);
    expect(yarn.items, isNotEmpty);
    expect(yarn.items.every((t) => t.swatches.isNotEmpty), isTrue);
    final brand = yarn.facets.firstWhere((f) => f.code == 'brand').values.first;
    final filtered = await repo.products(
      CatalogQuery(
        section: 'pryazha',
        filters: {
          'brand': {brand.value},
        },
      ),
      limit: 100,
    );
    expect(filtered.total, brand.count);
    expect(filtered.facets.firstWhere((f) => f.code == 'brand').values.length, greaterThan(1));
  });

  test('sort by price per 100 g', () async {
    final page = await repo.products(const CatalogQuery(section: 'pryazha', sort: SortOrder.pricePer100g), limit: 100);
    final prices = page.items.map((t) => t.price.per100g!.amountMinor).toList();
    expect(prices, [...prices]..sort());
  });

  test('palette lists available colors first', () async {
    final big = raw.reduce(
      (a, b) =>
          ((a['product'] as Json)['variants'] as List).length >= ((b['product'] as Json)['variants'] as List).length
          ? a
          : b,
    );
    final p = await repo.product((big['product'] as Json)['id'] as String);
    expect(p.variants.length, greaterThanOrEqualTo(60));
    final firstOut = p.variants.indexWhere((v) => !v.stock.available);
    if (firstOut >= 0) {
      expect(p.variants.skip(firstOut).every((v) => !v.stock.available), isTrue);
    }
  });

  test('search by color number with product word', () async {
    final product = raw.map((r) => r['product'] as Json).firstWhere((p) => (p['variants'] as List).length > 10);
    final variant = (product['variants'] as List).cast<Json>()[3];
    final number = (variant['swatch'] as Json)['number'] as String;
    final word = (product['name'] as String).split(' ').last;
    final page = await repo.products(CatalogQuery(query: '$word $number'), limit: 100);
    expect(page.items.map((t) => t.id), contains(product['id']));
  });

  test('search with wrong keyboard layout', () async {
    final page = await repo.products(const CatalogQuery(query: 'cgbws'), limit: 100); // "спицы"
    expect(page.total, greaterThan(0));
    expect(page.items.every((t) => t.name.toLowerCase().contains('спицы')), isTrue);
  });

  test('unknown product', () async {
    expect(() => repo.product('nope'), throwsA(isA<NotFoundException>()));
  });
}
