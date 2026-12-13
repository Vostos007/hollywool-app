import 'package:material_ui/material_ui.dart';

import '../data/cart_controller.dart';
import '../data/catalog_repository.dart';
import '../models.dart';
import '../search_text.dart';
import 'cart_screen.dart';
import 'price.dart';
import 'swatch.dart';

class ProductScreen extends StatefulWidget {
  const ProductScreen({
    super.key,
    required this.repository,
    required this.productId,
    this.title,
    this.variantId,
    this.cart,
  });

  final CatalogRepository repository;
  final CartController? cart;
  final String productId;
  final String? title;
  final String? variantId;

  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  late Future<Product> _future = widget.repository.product(widget.productId);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Product>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(
            appBar: AppBar(title: Text(widget.title ?? '')),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Не удалось открыть товар.\n${snap.error}', textAlign: TextAlign.center),
                  TextButton(
                    onPressed: () => setState(() => _future = widget.repository.product(widget.productId)),
                    child: const Text('Повторить'),
                  ),
                ],
              ),
            ),
          );
        }
        if (!snap.hasData) {
          return Scaffold(
            appBar: AppBar(title: Text(widget.title ?? '')),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        return _ProductView(product: snap.data!, initialVariantId: widget.variantId, cart: widget.cart);
      },
    );
  }
}

class _ProductView extends StatefulWidget {
  const _ProductView({required this.product, this.initialVariantId, this.cart});

  final Product product;
  final String? initialVariantId;
  final CartController? cart;

  @override
  State<_ProductView> createState() => _ProductViewState();
}

class _ProductViewState extends State<_ProductView> {
  static const collapsedCount = 12;

  late Variant _selected;
  final _paletteSearch = TextEditingController();
  String _filter = '';
  bool _expanded = false;
  int _qty = 1;

  Product get p => widget.product;

  @override
  void initState() {
    super.initState();
    _selected = p.variants.firstWhere(
      (v) => v.id == widget.initialVariantId,
      orElse: () => p.variants.firstWhere((v) => v.stock.available, orElse: () => p.variants.first),
    );
  }

  @override
  void dispose() {
    _paletteSearch.dispose();
    super.dispose();
  }

  List<Variant> get _visibleVariants {
    final f = normalize(_filter);
    if (f.isEmpty) return p.variants;
    final num = f.replaceFirst(RegExp('^0+'), '');
    return p.variants.where((v) {
      final s = v.swatch;
      if (s == null) return normalize(v.optionValues.values.join(' ')).contains(f);
      final n = (s.number ?? '').replaceFirst(RegExp('^0+'), '');
      return (num.isNotEmpty && n.startsWith(num)) || normalize(s.label).contains(f);
    }).toList();
  }

  void _select(Variant v) => setState(() {
    _selected = v;
    _qty = 1;
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final isColor = p.isColorProduct;
    final available = p.variants.where((v) => v.stock.available).length;
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: isColor ? 260 : 120,
            actions: [if (widget.cart != null) CartButton(cart: widget.cart!)],
            flexibleSpace: FlexibleSpaceBar(
              background: isColor ? _SelectedColorHero(variant: _selected) : const ColoredBox(color: Color(0xFFEFE8E0)),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverList.list(
              children: [
                if (p.brand != null) Text(p.brand!, style: t.labelLarge!.copyWith(color: scheme.primary)),
                Text(p.name, style: t.headlineSmall),
                if ((p.ratingCount ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.star_rounded, size: 18, color: Color(0xFFE0A100)),
                        Text(' ${p.ratingAverage?.toStringAsFixed(1)} · ${p.ratingCount} отзывов', style: t.bodySmall),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                PriceBlock(price: _selected.price, large: true),
                const SizedBox(height: 6),
                Text(
                  [
                    if (_selected.swatch != null) _selected.swatch!.label else ?_selected.name,
                    stockText(_selected.stock),
                  ].join(' · '),
                  key: const Key('selected-variant'),
                  style: t.bodyMedium!.copyWith(
                    color: _selected.stock.available ? Colors.green.shade800 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isColor
                            ? 'Цвета: ${p.variants.length}, в наличии $available'
                            : (p.options.firstOrNull?.name ?? 'Варианты'),
                        style: t.titleMedium,
                      ),
                    ),
                  ],
                ),
                if (isColor && p.variants.length > collapsedCount) ...[
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('palette-search'),
                    controller: _paletteSearch,
                    onChanged: (v) => setState(() => _filter = v),
                    decoration: InputDecoration(
                      hintText: 'Номер или название цвета',
                      prefixIcon: const Icon(Icons.palette_outlined),
                      suffixIcon: _filter.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() {
                                _paletteSearch.clear();
                                _filter = '';
                              }),
                            ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                _buildPalette(context),
                const SizedBox(height: 24),
                if (p.properties.isNotEmpty) ...[
                  Text('Характеристики', style: t.titleMedium),
                  const SizedBox(height: 8),
                  for (final prop in p.properties)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 130,
                            child: Text(prop.name, style: t.bodyMedium!.copyWith(color: Colors.black54)),
                          ),
                          Expanded(child: Text(prop.value, style: t.bodyMedium)),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                if ((p.descriptionHtml ?? '').isNotEmpty) ...[
                  Text('Описание', style: t.titleMedium),
                  const SizedBox(height: 8),
                  Text(_plainText(p.descriptionHtml!), style: t.bodyMedium),
                  const SizedBox(height: 16),
                ],
                if ((p.careHtml ?? '').isNotEmpty) ...[
                  Text('Уход', style: t.titleMedium),
                  const SizedBox(height: 8),
                  Text(_plainText(p.careHtml!), style: t.bodyMedium),
                ],
                const SizedBox(height: 100),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: _BuyBar(
        variant: _selected,
        qty: _qty,
        onQty: (q) => setState(() => _qty = q),
        cart: widget.cart,
      ),
    );
  }

  Widget _buildPalette(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final all = _visibleVariants;
    if (all.isEmpty) return Text('Нет цвета «$_filter»', style: t.bodyMedium);
    final collapse = _filter.isEmpty && !_expanded && all.length > collapsedCount;
    final shown = collapse ? all.take(collapsedCount).toList() : all;
    if (!p.isColorProduct) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final v in shown)
            ChoiceChip(
              label: Text(
                p.options.firstOrNull?.values
                        .where((o) => o.value == v.optionValues.values.firstOrNull)
                        .firstOrNull
                        ?.label ??
                    v.name ??
                    v.id,
              ),
              selected: v.id == _selected.id,
              onSelected: v.stock.available ? (_) => _select(v) : null,
            ),
        ],
      );
    }
    return Column(
      children: [
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 64,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: .78,
          ),
          itemCount: shown.length,
          itemBuilder: (_, i) {
            final v = shown[i];
            return InkWell(
              key: Key('swatch-${v.id}'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => _select(v),
              child: Column(
                children: [
                  const SizedBox(height: 4),
                  SwatchDot(swatch: v.swatch, size: 42, selected: v.id == _selected.id, available: v.stock.available),
                  const SizedBox(height: 2),
                  Text(
                    v.swatch?.number ?? '',
                    style: t.labelSmall!.copyWith(color: v.stock.available ? null : Colors.black38),
                  ),
                ],
              ),
            );
          },
        ),
        if (collapse)
          TextButton(
            key: const Key('palette-expand'),
            onPressed: () => setState(() => _expanded = true),
            child: Text('Показать все ${all.length}'),
          ),
      ],
    );
  }
}

String _plainText(String html) => html
    .replaceAll(RegExp(r'</p>\s*<p>'), '\n\n')
    .replaceAll(RegExp(r'<br\s*/?>'), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .trim();

class _SelectedColorHero extends StatelessWidget {
  const _SelectedColorHero({required this.variant});

  final Variant variant;

  @override
  Widget build(BuildContext context) {
    final colors = swatchColors(variant.swatch);
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors.length > 1
                  ? colors
                  : [Color.lerp(colors.first, Colors.white, .15)!, Color.lerp(colors.first, Colors.black, .15)!],
            ),
          ),
        ),
        Positioned(
          left: 16,
          bottom: 14,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .9),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(variant.swatch?.label ?? '', style: Theme.of(context).textTheme.labelLarge),
          ),
        ),
      ],
    );
  }
}

class _BuyBar extends StatelessWidget {
  const _BuyBar({required this.variant, required this.qty, required this.onQty, this.cart});

  final Variant variant;
  final int qty;
  final ValueChanged<int> onQty;
  final CartController? cart;

  Future<void> _add(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final c = cart;
    if (c == null) return;
    try {
      await c.add(variant, qty);
      final name = variant.swatch?.label ?? variant.name ?? '';
      messenger.showSnackBar(
        SnackBar(
          content: Text('Добавлено в корзину: $name, $qty шт.'),
          action: SnackBarAction(label: 'Открыть', onPressed: () => openCart(context, c)),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Не получилось добавить: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final max = variant.stock.maxOrderQuantity ?? 99;
    final can = variant.stock.available;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            if (can) ...[
              IconButton.outlined(onPressed: qty > 1 ? () => onQty(qty - 1) : null, icon: const Icon(Icons.remove)),
              SizedBox(
                width: 36,
                child: Text('$qty', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              ),
              IconButton.outlined(onPressed: qty < max ? () => onQty(qty + 1) : null, icon: const Icon(Icons.add)),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                key: const Key('add-to-cart'),
                onPressed: can && cart != null
                    ? () => _add(context)
                    : () => ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(content: Text('Подписка на поступление появится в следующей версии')),
                        ),
                child: Text(
                  can ? 'В корзину · ${Money(variant.price.current.amountMinor * qty)}' : 'Сообщить о поступлении',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
