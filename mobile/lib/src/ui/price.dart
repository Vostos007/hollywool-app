import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'theme.dart';

class PriceBlock extends StatelessWidget {
  const PriceBlock({super.key, required this.price, this.large = false});

  final PriceInfo price;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final main = (large ? t.headlineSmall : t.titleMedium)!.copyWith(fontWeight: FontWeight.w700);
    final sub = t.bodySmall!.copyWith(color: t.bodySmall!.color?.withValues(alpha: .7));
    final per = [
      if (price.per100g != null) '${price.per100g!.format(wholeRubles: true)} за 100 г',
      if (large && price.per100m != null) '${price.per100m!.format(wholeRubles: true)} за 100 м',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 6,
          children: [
            Text(
              '${price.from ? 'от ' : ''}${price.current}',
              style: main.copyWith(color: price.old != null ? Hw.terracotta : null),
            ),
            if (price.old != null) Text('${price.old}', style: sub.copyWith(decoration: TextDecoration.lineThrough)),
            if (large && price.unitLabel != null) Text(price.unitLabel!, style: sub),
          ],
        ),
        if (per.isNotEmpty) Text(per, style: sub),
      ],
    );
  }
}

String stockText(StockInfo s) {
  switch (s.level) {
    case StockLevel.inStock:
      return 'В наличии';
    case StockLevel.low:
      return s.quantity != null ? 'Осталось ${s.quantity} шт.' : 'Мало';
    case StockLevel.preorder:
      return 'Под заказ';
    case StockLevel.outOfStock:
      final d = s.restockDate;
      if (d == null) return 'Нет в наличии';
      const months = [
        'января',
        'февраля',
        'марта',
        'апреля',
        'мая',
        'июня',
        'июля',
        'августа',
        'сентября',
        'октября',
        'ноября',
        'декабря',
      ];
      return 'Нет в наличии · ожидается ${d.day} ${months[d.month - 1]}';
  }
}
