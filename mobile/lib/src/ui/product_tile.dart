import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'price.dart';
import 'swatch.dart';

const _badgeLabels = {
  'new': 'Новинка',
  'sale': 'Скидка',
  'last_skein': 'Последний моток',
  'free_pattern': 'Описание в подарок',
  'double_bonus': 'x2 бонусы',
};

class ProductTileCard extends StatelessWidget {
  const ProductTileCard({super.key, required this.tile, required this.onTap});

  final ProductTile tile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final extra = tile.variantCount - tile.swatches.length;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The cover takes whatever the text leaves, so long names never overflow the tile.
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: tile.inStock ? 1 : .45,
                    child: YarnCover(swatches: tile.swatches),
                  ),
                  if (tile.badges.isNotEmpty)
                    Positioned(
                      left: 6,
                      top: 6,
                      right: 6,
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final b in tile.badges.take(2))
                            if (_badgeLabels[b] != null)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: b == 'sale' ? Colors.red.shade700 : Colors.white.withValues(alpha: .92),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  _badgeLabels[b]!,
                                  style: t.labelSmall!.copyWith(color: b == 'sale' ? Colors.white : null),
                                ),
                              ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (tile.swatches.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          for (final s in tile.swatches.take(5))
                            Padding(
                              padding: const EdgeInsets.only(right: 3),
                              child: SwatchDot(swatch: s, size: 16),
                            ),
                          if (extra > 0) Text(' +$extra', style: t.labelSmall),
                        ],
                      ),
                    ),
                  Text(tile.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                  if (tile.shortFacts['skein'] != null)
                    Text(tile.shortFacts['skein']!, style: t.bodySmall!.copyWith(color: Colors.black54)),
                  const SizedBox(height: 4),
                  if (tile.inStock)
                    PriceBlock(price: tile.price)
                  else
                    Text('Нет в наличии', style: t.bodyMedium!.copyWith(color: Colors.black54)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
