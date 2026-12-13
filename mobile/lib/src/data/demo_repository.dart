import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../search_text.dart';
import 'catalog_repository.dart';

/// Catalog that runs fully on the phone from the bundled synthetic fixture
/// (tools/fixtures/generate_catalog.py --size demo). Used when the app is built without API_BASE_URL,
/// so a test build works with no server at all. Logic mirrors the BFF read model.
class DemoCatalogRepository implements CatalogRepository {
  DemoCatalogRepository({AssetBundle? bundle, this.assetPath = 'assets/demo/catalog.json'})
    : _bundle = bundle ?? rootBundle;

  /// For tests: build straight from already decoded fixture JSON.
  DemoCatalogRepository.fromJson(Json catalog) : _bundle = null, assetPath = '' {
    _data = Future.value(_DemoData.parse(catalog));
  }

  final AssetBundle? _bundle;
  final String assetPath;
  Future<_DemoData>? _data;

  Future<_DemoData> get _loaded => _data ??= _load();

  Future<_DemoData> _load() async {
    final text = await _bundle!.loadString(assetPath);
    final json = await compute(_decode, text);
    return _DemoData.parse(json);
  }

  static Json _decode(String text) => jsonDecode(text) as Json;

  @override
  Future<List<Section>> sections() async => (await _loaded).sections;

  @override
  Future<Product> product(String idOrSlug) async {
    final d = await _loaded;
    final item = d.byId[idOrSlug] ?? d.bySlug[idOrSlug];
    if (item == null) throw NotFoundException(idOrSlug);
    return item.product;
  }

  @override
  Future<ProductPage> products(CatalogQuery query, {String? cursor, int limit = 24}) async {
    final d = await _loaded;
    final q = query.query?.trim() ?? '';
    Map<String, double>? rank;
    if (q.isNotEmpty) rank = d.search(q);

    bool matches(_Item it, {String? skipFacet}) {
      if (query.section != null && q.isEmpty && !it.sectionPath.contains(query.section)) return false;
      if (query.inStock && !it.tile.inStock) return false;
      if (rank != null && !rank.containsKey(it.product.id)) return false;
      for (final e in query.filters.entries) {
        if (e.key == skipFacet || e.value.isEmpty) continue;
        final have = it.facets[e.key] ?? const <String>[];
        if (!have.any(e.value.contains)) return false;
      }
      return true;
    }

    final hits = d.items.where(matches).toList();
    int byPopularity(_Item a, _Item b) => b.popularity.compareTo(a.popularity);
    final cmp = switch (query.sort) {
      SortOrder.popular when rank != null => (_Item a, _Item b) {
        final r = rank![b.product.id]!.compareTo(rank[a.product.id]!);
        return r != 0 ? r : byPopularity(a, b);
      },
      SortOrder.popular => byPopularity,
      SortOrder.newest => (_Item a, _Item b) => b.createdAt.compareTo(a.createdAt),
      SortOrder.priceAsc => (_Item a, _Item b) => a.priceMin.compareTo(b.priceMin),
      SortOrder.priceDesc => (_Item a, _Item b) => b.priceMin.compareTo(a.priceMin),
      SortOrder.pricePer100g => (_Item a, _Item b) => (a.per100gMin ?? 1 << 40).compareTo(b.per100gMin ?? 1 << 40),
      SortOrder.name => (_Item a, _Item b) => a.product.name.compareTo(b.product.name),
    };
    hits.sort(cmp);

    final offset = int.tryParse(cursor ?? '') ?? 0;
    final page = hits.skip(offset).take(limit).map((it) => it.tile).toList();
    final next = offset + page.length;

    final facets = <Facet>[];
    for (final def in d.facetDefs) {
      final counts = <String, int>{};
      for (final it in d.items) {
        if (!matches(it, skipFacet: def.code)) continue;
        for (final v in it.facets[def.code] ?? const <String>[]) {
          counts[v] = (counts[v] ?? 0) + 1;
        }
      }
      final values = [
        for (final v in def.values)
          if ((counts[v.value] ?? 0) > 0)
            FacetValue(value: v.value, label: v.label, count: counts[v.value]!, hex: v.hex),
      ];
      if (values.isNotEmpty) facets.add(Facet(code: def.code, name: def.name, kind: def.kind, values: values));
    }
    return ProductPage(
      items: page,
      facets: facets,
      total: hits.length,
      nextCursor: next < hits.length ? '$next' : null,
    );
  }
}

class _Item {
  _Item(this.product, this.tile, this.sectionPath, this.facets, this.popularity, this.createdAt, this.searchText);

  final Product product;
  final ProductTile tile;
  final List<String> sectionPath;
  final Map<String, List<String>> facets;
  final int popularity;
  final String createdAt;
  final String searchText;

  int get priceMin => tile.price.current.amountMinor;
  int? get per100gMin => product.variants
      .map((v) => v.price.per100g?.amountMinor)
      .whereType<int>()
      .fold<int?>(null, (m, x) => m == null || x < m ? x : m);
}

class _DemoData {
  _DemoData(this.sections, this.facetDefs, this.items)
    : byId = {for (final it in items) it.product.id: it},
      bySlug = {for (final it in items) it.product.slug: it};

  factory _DemoData.parse(Json json) {
    final sections = (json['sections'] as List).cast<Json>().map(Section.fromJson).toList();
    final facetDefs = (json['facets'] as List).cast<Json>().map((f) {
      final values = (f['values'] as List).cast<Json>().map((v) => {...v, 'count': 0}).toList();
      return Facet.fromJson({...f, 'values': values});
    }).toList();
    final items = (json['products'] as List).cast<Json>().map(_buildItem).toList();
    return _DemoData(sections, facetDefs, items);
  }

  final List<Section> sections;
  final List<Facet> facetDefs;
  final List<_Item> items;
  final Map<String, _Item> byId;
  final Map<String, _Item> bySlug;

  /// Same idea as the BFF search: words in the name and properties, color number, color name, layout fix.
  Map<String, double> search(String text) {
    final rank = <String, double>{};
    void bump(String id, double score) {
      if ((rank[id] ?? -1) < score) rank[id] = score;
    }

    final queries = [normalize(text), ?layoutSwap(text)];
    for (final q in queries) {
      final toks = tokens(q);
      final numbers = toks.where((t) => int.tryParse(t) != null).toList();
      final words = toks.where((t) => int.tryParse(t) == null).toList();
      for (final it in items) {
        final wordsInProduct = words.every(it.searchText.contains);
        if (words.isNotEmpty && wordsInProduct) bump(it.product.id, 2);
        for (final v in it.product.variants) {
          final s = v.swatch;
          if (s == null) continue;
          final label = normalize(s.label);
          if (numbers.isNotEmpty) {
            final n = s.number ?? '';
            final numberHit = numbers.any(
              (x) => x == n || x.replaceFirst(RegExp('^0+'), '') == n.replaceFirst(RegExp('^0+'), ''),
            );
            if (numberHit && words.every((w) => it.searchText.contains(w) || label.contains(w))) bump(it.product.id, 3);
          } else if (words.isNotEmpty && words.every(label.contains)) {
            bump(it.product.id, 1.5);
          }
        }
      }
    }
    return rank;
  }
}

const _stockOrder = {StockLevel.inStock: 0, StockLevel.low: 0, StockLevel.preorder: 0, StockLevel.outOfStock: 1};

_Item _buildItem(Json raw) {
  final productJson = raw['product'] as Json;
  final meta = raw['meta'] as Json;
  final product = Product.fromJson(productJson);
  // Available colors first, then by number: the palette starts with what can be bought.
  final variants = [...product.variants]
    ..sort((a, b) {
      final s = _stockOrder[a.stock.level]!.compareTo(_stockOrder[b.stock.level]!);
      if (s != 0) return s;
      final an = a.swatch?.number ?? a.optionValues.values.firstOrNull ?? '';
      final bn = b.swatch?.number ?? b.optionValues.values.firstOrNull ?? '';
      return an.padLeft(6, '0').compareTo(bn.padLeft(6, '0'));
    });
  final sorted = Product(
    id: product.id,
    slug: product.slug,
    name: product.name,
    brand: product.brand,
    descriptionHtml: product.descriptionHtml,
    careHtml: product.careHtml,
    variants: variants,
    options: product.options,
    properties: product.properties,
    ratingAverage: product.ratingAverage,
    ratingCount: product.ratingCount,
  );
  final cheapest = variants.reduce((a, b) => a.price.current.amountMinor <= b.price.current.amountMinor ? a : b);
  final differentPrices = variants.map((v) => v.price.current.amountMinor).toSet().length > 1;
  final tile = ProductTile(
    id: product.id,
    slug: product.slug,
    name: product.name,
    brand: product.brand,
    price: PriceInfo(
      current: cheapest.price.current,
      old: cheapest.price.old,
      from: differentPrices,
      per100g: cheapest.price.per100g,
      per100m: cheapest.price.per100m,
      unitLabel: cheapest.price.unitLabel,
    ),
    inStock: variants.any((v) => v.stock.available),
    badges: (meta['badges'] as List?)?.whereType<String>().toList() ?? const [],
    shortFacts: (meta['shortFacts'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? const {},
    swatches: variants.map((v) => v.swatch).whereType<YarnSwatch>().take(6).toList(),
    variantCount: variants.length,
  );
  final facets = (meta['facets'] as Map).map((k, v) => MapEntry('$k', (v as List).whereType<String>().toList()));
  final searchText = normalize(
    [product.name, product.brand ?? '', ...product.properties.map((p) => p.value)].join(' '),
  );
  return _Item(
    sorted,
    tile,
    (meta['sectionPath'] as List).whereType<String>().toList(),
    facets,
    (meta['popularity'] as num?)?.toInt() ?? 0,
    meta['createdAt'] as String? ?? '',
    searchText,
  );
}
