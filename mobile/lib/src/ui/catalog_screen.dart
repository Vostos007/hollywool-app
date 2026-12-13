import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../data/catalog_repository.dart';
import '../data/cart_controller.dart';
import '../models.dart';
import '../update/updater.dart';
import 'about_screen.dart';
import 'cart_screen.dart';
import 'login_screen.dart';
import 'theme.dart';
import 'filters_sheet.dart';
import 'product_screen.dart';
import 'product_tile.dart';

class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key, required this.repository, this.banner, this.updater, this.cart});

  final CatalogRepository repository;

  /// Optional widget above the list (the update banner).
  final Widget? banner;

  /// Opens "О приложении" (version and "check for updates") from the header.
  final Updater? updater;

  /// Cart state; null hides the cart (tests of other screens).
  final CartController? cart;

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  static const _pageSize = 24;

  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  CatalogQuery _query = const CatalogQuery();
  List<Section> _sections = const [];
  final List<ProductTile> _items = [];
  List<Facet> _facets = const [];
  int _total = 0;
  String? _cursor;
  bool _loading = false;
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    widget.repository.sections().then((s) {
      if (mounted) setState(() => _sections = s);
    }, onError: (Object _) {});
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 600 && !_loading && _cursor != null) _loadMore();
  }

  Future<void> _reload() async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.repository.products(_query, limit: _pageSize);
      if (!mounted || gen != _generation) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _facets = page.facets;
        _total = page.total;
        _cursor = page.nextCursor;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (e) {
      if (mounted && gen == _generation) setState(() => _error = e);
    } finally {
      if (mounted && gen == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    final gen = _generation;
    setState(() => _loading = true);
    try {
      final page = await widget.repository.products(_query, cursor: _cursor, limit: _pageSize);
      if (!mounted || gen != _generation) return;
      setState(() {
        _items.addAll(page.items);
        _cursor = page.nextCursor;
      });
    } catch (e) {
      if (mounted && gen == _generation) setState(() => _error = e);
    } finally {
      if (mounted && gen == _generation) setState(() => _loading = false);
    }
  }

  void _setQuery(CatalogQuery q) {
    _query = q;
    unawaited(_reload());
  }

  void _onSearchChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      final t = text.trim();
      _setQuery(t.isEmpty ? _query.copyWith(clearQuery: true) : _query.copyWith(query: t));
    });
  }

  Future<void> _openFilters() async {
    final q = await showFiltersSheet(context, _query, _facets);
    if (q != null) _setQuery(q);
  }

  void _openProduct(ProductTile tile) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ProductScreen(repository: widget.repository, productId: tile.id, title: tile.name, cart: widget.cart),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final searching = (_query.query ?? '').isNotEmpty;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _reload,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(
                    children: [
                      const Wordmark(),
                      const Spacer(),
                      if (AppConfig.demoMode)
                        Tooltip(
                          message: 'Тестовый каталог: товары и цены выдуманы',
                          child: Chip(
                            label: const Text('демо'),
                            visualDensity: VisualDensity.compact,
                            labelStyle: t.labelSmall,
                          ),
                        ),
                      if (widget.cart?.auth != null)
                        AccountButton(
                          auth: widget.cart!.auth!,
                          orders: () => widget.cart!.canCheckout ? widget.cart!.checkout : null,
                        ),
                      if (widget.cart != null) CartButton(cart: widget.cart!),
                      if (widget.updater != null)
                        IconButton(
                          key: const Key('about'),
                          tooltip: 'О приложении и обновления',
                          icon: const Icon(Icons.info_outline),
                          onPressed: () =>
                              Navigator.of(context)
                                  .push(MaterialPageRoute<void>(builder: (_) => AboutScreen(updater: widget.updater!))),
                        ),
                    ],
                  ),
                ),
              ),
              if (widget.banner != null) SliverToBoxAdapter(child: widget.banner),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: TextField(
                    key: const Key('search'),
                    controller: _searchCtrl,
                    onChanged: _onSearchChanged,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Пряжа, бренд или номер цвета',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                _searchCtrl.clear();
                                _onSearchChanged('');
                              },
                            ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(child: _buildChips()),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _loading && _items.isEmpty ? 'Загрузка…' : '${searching ? 'Найдено' : 'Товаров'}: $_total',
                          style: t.bodySmall,
                        ),
                      ),
                      PopupMenuButton<SortOrder>(
                        tooltip: 'Сортировка',
                        initialValue: _query.sort,
                        onSelected: (s) => _setQuery(_query.copyWith(sort: s)),
                        itemBuilder: (_) => [
                          for (final s in SortOrder.values) PopupMenuItem(value: s, child: Text(s.label)),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.sort, size: 18),
                              const SizedBox(width: 4),
                              Text(_query.sort.label, style: t.bodySmall),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('filters'),
                        tooltip: 'Фильтры',
                        onPressed: _facets.isEmpty ? null : _openFilters,
                        icon: Badge(
                          isLabelVisible: _query.activeFilterCount > 0,
                          label: Text('${_query.activeFilterCount}'),
                          child: const Icon(Icons.tune),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_error != null && _items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _ErrorView(error: _error!, onRetry: _reload),
                )
              else if (!_loading && _items.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      'Ничего не нашлось.\nПопробуйте другое слово или номер цвета.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  sliver: SliverLayoutBuilder(
                    builder: (context, constraints) {
                      // Tile height = square-ish cover + text block that grows with the system font size.
                      final width = constraints.crossAxisExtent;
                      final columns = (width / 200).ceil().clamp(2, 6);
                      final tileWidth = (width - 10 * (columns - 1)) / columns;
                      final textBlock = MediaQuery.textScalerOf(context).scale(1) * 150;
                      return SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisSpacing: 16,
                          crossAxisSpacing: 16,
                          mainAxisExtent: tileWidth / 1.4 + textBlock,
                        ),
                        itemCount: _items.length,
                        itemBuilder: (_, i) => ProductTileCard(tile: _items[i], onTap: () => _openProduct(_items[i])),
                      );
                    },
                  ),
                ),
              if (_loading && _items.isNotEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChips() {
    final roots = _sections;
    final active = _query.section;
    Section? activeRoot;
    for (final r in roots) {
      if (r.slug == active || r.children.any((c) => c.slug == active)) activeRoot = r;
    }
    final chips = <Widget>[
      ChoiceChip(
        label: const Text('Все'),
        selected: active == null,
        onSelected: (_) => _setQuery(_query.copyWith(clearSection: true)),
      ),
      for (final s in roots)
        ChoiceChip(
          label: Text(s.name),
          selected: activeRoot == s,
          onSelected: (_) => _setQuery(_query.copyWith(section: s.slug, filters: const {})),
        ),
    ];
    final sub = activeRoot?.children ?? const <Section>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: chips.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => chips[i],
          ),
        ),
        if (sub.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: sub.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) => FilterChip(
                visualDensity: VisualDensity.compact,
                label: Text(sub[i].name),
                selected: active == sub[i].slug,
                onSelected: (on) => _setQuery(_query.copyWith(section: on ? sub[i].slug : activeRoot!.slug)),
              ),
            ),
          ),
      ],
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.error, required this.onRetry});

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off, size: 40),
          const SizedBox(height: 8),
          Text('Не удалось загрузить каталог.\n$error', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: onRetry, child: const Text('Повторить')),
        ],
      ),
    ),
  );
}
