// Dart models for the catalog part of contracts/mobile-api/openapi.yaml.
// Hand-written on purpose: a few small classes are lighter than a code generator.

typedef Json = Map<String, dynamic>;

List<T> _list<T>(Object? raw, T Function(Json) parse) =>
    raw is List ? raw.whereType<Map<String, dynamic>>().map(parse).toList() : <T>[];

class Money {
  const Money(this.amountMinor, [this.currency = 'RUB']);

  factory Money.fromJson(Json j) => Money((j['amountMinor'] as num).toInt(), (j['currency'] as String?) ?? 'RUB');

  final int amountMinor;
  final String currency;

  /// "1 358 ₽" (kopecks shown only when present). [wholeRubles] rounds, for "per 100 g" style prices.
  String format({bool wholeRubles = false}) {
    final minor = wholeRubles ? (amountMinor / 100).round() * 100 : amountMinor;
    final rub = minor ~/ 100;
    final kop = minor.abs() % 100;
    final digits = rub.abs().toString();
    final buf = StringBuffer(rub < 0 ? '−' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(' ');
      buf.write(digits[i]);
    }
    if (kop != 0) buf.write(',${kop.toString().padLeft(2, '0')}');
    buf.write(currency == 'RUB' ? ' ₽' : ' $currency');
    return buf.toString();
  }

  @override
  String toString() => format();
}

class PriceInfo {
  const PriceInfo({required this.current, this.old, this.from = false, this.per100g, this.per100m, this.unitLabel});

  factory PriceInfo.fromJson(Json j) => PriceInfo(
    current: Money.fromJson(j['current'] as Json),
    old: j['old'] is Map ? Money.fromJson(j['old'] as Json) : null,
    from: (j['from'] as bool?) ?? false,
    per100g: j['per100g'] is Map ? Money.fromJson(j['per100g'] as Json) : null,
    per100m: j['per100m'] is Map ? Money.fromJson(j['per100m'] as Json) : null,
    unitLabel: j['unitLabel'] as String?,
  );

  final Money current;
  final Money? old;
  final bool from;
  final Money? per100g;
  final Money? per100m;
  final String? unitLabel;
}

enum StockLevel { inStock, low, outOfStock, preorder }

class StockInfo {
  const StockInfo({required this.level, this.quantity, this.restockDate, this.maxOrderQuantity});

  factory StockInfo.fromJson(Json j) => StockInfo(
    level: switch (j['level']) {
      'in_stock' => StockLevel.inStock,
      'low' => StockLevel.low,
      'preorder' => StockLevel.preorder,
      _ => StockLevel.outOfStock,
    },
    quantity: (j['quantity'] as num?)?.toInt(),
    restockDate: j['restockDate'] is String ? DateTime.tryParse(j['restockDate'] as String) : null,
    maxOrderQuantity: (j['maxOrderQuantity'] as num?)?.toInt(),
  );

  final StockLevel level;
  final int? quantity;
  final DateTime? restockDate;
  final int? maxOrderQuantity;

  bool get available => level != StockLevel.outOfStock;
}

class YarnSwatch {
  const YarnSwatch({required this.label, this.number, this.hex = const [], this.colorFamily});

  factory YarnSwatch.fromJson(Json j) => YarnSwatch(
    label: j['label'] as String,
    number: j['number'] as String?,
    hex: (j['hex'] as List?)?.whereType<String>().toList() ?? const [],
    colorFamily: j['colorFamily'] as String?,
  );

  final String label;
  final String? number;
  final List<String> hex;
  final String? colorFamily;

  /// Color name without the number: "07 Пыльный шафрановый" -> "Пыльный шафрановый".
  String get name {
    final n = number;
    if (n != null && label.startsWith('$n ')) return label.substring(n.length + 1);
    return label;
  }
}

class Variant {
  const Variant({
    required this.id,
    required this.productId,
    required this.price,
    required this.stock,
    this.name,
    this.swatch,
    this.optionValues = const {},
    this.weightG,
    this.lengthM,
    this.bonusRate,
    this.discontinued = false,
  });

  factory Variant.fromJson(Json j) => Variant(
    id: j['id'] as String,
    productId: j['productId'] as String,
    name: j['name'] as String?,
    price: PriceInfo.fromJson(j['price'] as Json),
    stock: StockInfo.fromJson(j['stock'] as Json),
    swatch: j['swatch'] is Map ? YarnSwatch.fromJson(j['swatch'] as Json) : null,
    optionValues: (j['optionValues'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? const {},
    weightG: (j['weightG'] as num?)?.toDouble(),
    lengthM: (j['lengthM'] as num?)?.toDouble(),
    bonusRate: (j['bonusRate'] as num?)?.toDouble(),
    discontinued: (j['discontinued'] as bool?) ?? false,
  );

  final String id;
  final String productId;
  final String? name;
  final PriceInfo price;
  final StockInfo stock;
  final YarnSwatch? swatch;
  final Map<String, String> optionValues;
  final double? weightG;
  final double? lengthM;
  final double? bonusRate;
  final bool discontinued;
}

class OptionValue {
  const OptionValue(this.value, this.label);
  final String value;
  final String label;
}

class ProductOption {
  const ProductOption({required this.code, required this.name, required this.values});

  factory ProductOption.fromJson(Json j) => ProductOption(
    code: j['code'] as String,
    name: j['name'] as String,
    values: _list(j['values'], (v) => OptionValue(v['value'] as String, v['label'] as String)),
  );

  final String code;
  final String name;
  final List<OptionValue> values;
}

class Product {
  const Product({
    required this.id,
    required this.slug,
    required this.name,
    required this.variants,
    required this.options,
    this.brand,
    this.descriptionHtml,
    this.careHtml,
    this.properties = const [],
    this.ratingAverage,
    this.ratingCount,
  });

  factory Product.fromJson(Json j) => Product(
    id: j['id'] as String,
    slug: j['slug'] as String,
    name: j['name'] as String,
    brand: j['brand'] as String?,
    descriptionHtml: j['descriptionHtml'] as String?,
    careHtml: j['careHtml'] as String?,
    variants: _list(j['variants'], Variant.fromJson),
    options: _list(j['options'], ProductOption.fromJson),
    properties: _list(j['properties'], (p) => (name: p['name'] as String, value: p['value'] as String)),
    ratingAverage: ((j['rating'] as Map?)?['average'] as num?)?.toDouble(),
    ratingCount: ((j['rating'] as Map?)?['count'] as num?)?.toInt(),
  );

  final String id;
  final String slug;
  final String name;
  final String? brand;
  final String? descriptionHtml;
  final String? careHtml;
  final List<Variant> variants;
  final List<ProductOption> options;
  final List<({String name, String value})> properties;
  final double? ratingAverage;
  final int? ratingCount;

  bool get isColorProduct => variants.any((v) => v.swatch != null);
}

class ProductTile {
  const ProductTile({
    required this.id,
    required this.slug,
    required this.name,
    required this.price,
    required this.inStock,
    this.brand,
    this.badges = const [],
    this.shortFacts = const {},
    this.swatches = const [],
    this.variantCount = 1,
  });

  factory ProductTile.fromJson(Json j) => ProductTile(
    id: j['id'] as String,
    slug: j['slug'] as String,
    name: j['name'] as String,
    brand: j['brand'] as String?,
    price: PriceInfo.fromJson(j['price'] as Json),
    inStock: j['inStock'] as bool,
    badges: (j['badges'] as List?)?.whereType<String>().toList() ?? const [],
    shortFacts: (j['shortFacts'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ?? const {},
    swatches: _list(j['swatches'], YarnSwatch.fromJson),
    variantCount: (j['variantCount'] as num?)?.toInt() ?? 1,
  );

  final String id;
  final String slug;
  final String name;
  final String? brand;
  final PriceInfo price;
  final bool inStock;
  final List<String> badges;
  final Map<String, String> shortFacts;
  final List<YarnSwatch> swatches;
  final int variantCount;
}

class FacetValue {
  const FacetValue({required this.value, required this.label, required this.count, this.hex});

  factory FacetValue.fromJson(Json j) => FacetValue(
    value: j['value'] as String,
    label: j['label'] as String,
    count: (j['count'] as num).toInt(),
    hex: j['hex'] as String?,
  );

  final String value;
  final String label;
  final int count;
  final String? hex;
}

class Facet {
  const Facet({required this.code, required this.name, required this.kind, this.values = const []});

  factory Facet.fromJson(Json j) => Facet(
    code: j['code'] as String,
    name: j['name'] as String,
    kind: j['kind'] as String,
    values: _list(j['values'], FacetValue.fromJson),
  );

  final String code;
  final String name;
  final String kind; // list | range | color
  final List<FacetValue> values;
}

class ProductPage {
  const ProductPage({required this.items, required this.facets, this.total = 0, this.nextCursor});

  factory ProductPage.fromJson(Json j) => ProductPage(
    items: _list(j['items'], ProductTile.fromJson),
    facets: _list(j['facets'], Facet.fromJson),
    total: (j['total'] as num?)?.toInt() ?? 0,
    nextCursor: j['nextCursor'] as String?,
  );

  final List<ProductTile> items;
  final List<Facet> facets;
  final int total;
  final String? nextCursor;
}

class Section {
  const Section({
    required this.id,
    required this.slug,
    required this.name,
    this.productCount = 0,
    this.children = const [],
  });

  factory Section.fromJson(Json j) => Section(
    id: j['id'] as String,
    slug: j['slug'] as String,
    name: j['name'] as String,
    productCount: (j['productCount'] as num?)?.toInt() ?? 0,
    children: _list(j['children'], Section.fromJson),
  );

  final String id;
  final String slug;
  final String name;
  final int productCount;
  final List<Section> children;
}

enum SortOrder {
  popular('popular', 'Популярные'),
  newest('new', 'Новинки'),
  priceAsc('price_asc', 'Сначала дешевле'),
  priceDesc('price_desc', 'Сначала дороже'),
  pricePer100g('price_per_100g_asc', 'Дешевле за 100 г'),
  name('name', 'По названию');

  const SortOrder(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

/// What the catalog screen asks for. Search is the same list with a query.
class CatalogQuery {
  const CatalogQuery({
    this.section,
    this.query,
    this.filters = const {},
    this.inStock = false,
    this.sort = SortOrder.popular,
  });

  final String? section;
  final String? query;
  final Map<String, Set<String>> filters;
  final bool inStock;
  final SortOrder sort;

  CatalogQuery copyWith({
    String? section,
    bool clearSection = false,
    String? query,
    bool clearQuery = false,
    Map<String, Set<String>>? filters,
    bool? inStock,
    SortOrder? sort,
  }) => CatalogQuery(
    section: clearSection ? null : (section ?? this.section),
    query: clearQuery ? null : (query ?? this.query),
    filters: filters ?? this.filters,
    inStock: inStock ?? this.inStock,
    sort: sort ?? this.sort,
  );

  int get activeFilterCount => filters.values.fold(0, (n, s) => n + s.length) + (inStock ? 1 : 0);
}

// ---------------------------------------------------------------------------------------------- cart

enum CartProblem { outOfStock, notEnoughStock, priceChanged, discontinued }

CartProblem? _cartProblem(Object? v) => switch (v) {
  'out_of_stock' => CartProblem.outOfStock,
  'not_enough_stock' => CartProblem.notEnoughStock,
  'price_changed' => CartProblem.priceChanged,
  'discontinued' => CartProblem.discontinued,
  _ => null,
};

class CartLine {
  const CartLine({
    required this.variant,
    required this.quantity,
    required this.lineEstimate,
    this.services = const [],
    this.problem,
  });

  factory CartLine.fromJson(Json j) => CartLine(
    variant: Variant.fromJson(j['variant'] as Json),
    quantity: (j['quantity'] as num).toInt(),
    services: (j['services'] as List?)?.whereType<String>().toList() ?? const [],
    lineEstimate: Money.fromJson(j['lineEstimate'] as Json),
    problem: _cartProblem(j['problem']),
  );

  final Variant variant;
  final int quantity;
  final List<String> services;
  final Money lineEstimate;
  final CartProblem? problem;
}

class Cart {
  const Cart({required this.id, required this.lines, required this.estimate, this.estimateNote = ''});

  factory Cart.fromJson(Json j) => Cart(
    id: j['id'] as String,
    lines: _list(j['lines'], CartLine.fromJson),
    estimate: Money.fromJson(j['estimate'] as Json),
    estimateNote: (j['estimateNote'] as String?) ?? '',
  );

  static const empty = Cart(id: '', lines: [], estimate: Money(0));

  final String id;
  final List<CartLine> lines;
  final Money estimate;
  final String estimateNote;

  /// Number of skeins/items, for the badge on the cart icon.
  int get itemCount => lines.fold(0, (n, l) => n + l.quantity);

  int quantityOf(String variantId) => lines.where((l) => l.variant.id == variantId).fold(0, (n, l) => n + l.quantity);
}
