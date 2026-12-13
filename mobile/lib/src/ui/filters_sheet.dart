import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'swatch.dart';

/// Bottom sheet with facets of the current list. Returns the new filter set, or null if closed.
Future<CatalogQuery?> showFiltersSheet(BuildContext context, CatalogQuery query, List<Facet> facets) {
  return showModalBottomSheet<CatalogQuery>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _FiltersSheet(query: query, facets: facets),
  );
}

class _FiltersSheet extends StatefulWidget {
  const _FiltersSheet({required this.query, required this.facets});

  final CatalogQuery query;
  final List<Facet> facets;

  @override
  State<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends State<_FiltersSheet> {
  late final Map<String, Set<String>> _selected = {
    for (final e in widget.query.filters.entries) e.key: {...e.value},
  };
  late bool _inStock = widget.query.inStock;

  void _toggle(String code, String value) => setState(() {
    final set = _selected.putIfAbsent(code, () => <String>{});
    if (!set.remove(value)) set.add(value);
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .85,
      maxChildSize: .95,
      builder: (context, controller) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(
              children: [
                Expanded(child: Text('Фильтры', style: t.titleLarge)),
                TextButton(
                  onPressed: () => setState(() {
                    _selected.clear();
                    _inStock = false;
                  }),
                  child: const Text('Сбросить'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Только в наличии'),
                  value: _inStock,
                  onChanged: (v) => setState(() => _inStock = v),
                ),
                for (final f in widget.facets) ...[
                  const SizedBox(height: 12),
                  Text(f.name, style: t.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in f.values)
                        FilterChip(
                          avatar: f.kind == 'color' && v.hex != null
                              ? SwatchDot(
                                  swatch: YarnSwatch(label: v.label, hex: [v.hex!]),
                                  size: 18,
                                )
                              : null,
                          label: Text('${v.label} · ${v.count}'),
                          selected: _selected[f.code]?.contains(v.value) ?? false,
                          onSelected: (_) => _toggle(f.code, v.value),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(
                    widget.query.copyWith(
                      filters: {
                        for (final e in _selected.entries)
                          if (e.value.isNotEmpty) e.key: e.value,
                      },
                      inStock: _inStock,
                    ),
                  ),
                  child: const Text('Показать'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
