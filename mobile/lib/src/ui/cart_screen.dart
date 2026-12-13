import 'package:material_ui/material_ui.dart';

import '../data/cart_controller.dart';
import '../models.dart';
import 'checkout_screen.dart';
import 'login_screen.dart';
import 'swatch.dart';
import 'theme.dart';

String problemText(CartProblem p) => switch (p) {
  CartProblem.outOfStock => 'Закончилось — не войдёт в заказ',
  CartProblem.notEnoughStock => 'Столько нет в наличии — уменьшите количество',
  CartProblem.priceChanged => 'Цена изменилась',
  CartProblem.discontinued => 'Снято с продажи',
};

/// Cart icon with the number of items, for app bars and headers.
class CartButton extends StatelessWidget {
  const CartButton({super.key, required this.cart});

  final CartController cart;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: cart,
      builder: (context, _) {
        final n = cart.cart.itemCount;
        return IconButton(
          key: const Key('cart'),
          tooltip: 'Корзина',
          onPressed: () => openCart(context, cart),
          icon: Badge(
            isLabelVisible: n > 0,
            label: Text(n > 99 ? '99+' : '$n'),
            child: const Icon(Icons.shopping_bag_outlined),
          ),
        );
      },
    );
  }
}

void openCart(BuildContext context, CartController cart) {
  ScaffoldMessenger.of(context).hideCurrentSnackBar(); // "added to cart" belongs to the product screen
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CartScreen(cart: cart)));
}

class CartScreen extends StatefulWidget {
  const CartScreen({super.key, required this.cart});

  final CartController cart;

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  @override
  void initState() {
    super.initState();
    // Prices and stock may have changed since the last visit; reload after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.cart.load());
  }

  Future<void> _guard(Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Не получилось: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: widget.cart,
      builder: (context, _) {
        final c = widget.cart.cart;
        return Scaffold(
          appBar: AppBar(
            title: Text(c.lines.isEmpty ? 'Корзина' : 'Корзина · ${c.itemCount}'),
            bottom: widget.cart.busy
                ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
                : null,
          ),
          body: c.lines.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.shopping_bag_outlined, size: 56),
                        const SizedBox(height: 12),
                        Text('В корзине пока пусто', style: t.titleMedium),
                        const SizedBox(height: 4),
                        Text('Выберите пряжу и цвет в каталоге', style: t.bodyMedium, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(Hw.s3),
                  itemCount: c.lines.length,
                  separatorBuilder: (_, _) => const SizedBox(height: Hw.s2),
                  itemBuilder: (context, i) => Card(
                    child: _LineTile(
                      line: c.lines[i],
                      onQuantity: (q) => _guard(() => widget.cart.setQuantity(c.lines[i].variant.id, q)),
                      onRemove: () => _guard(() => widget.cart.remove(c.lines[i].variant.id)),
                    ),
                  ),
                ),
          bottomNavigationBar: c.lines.isEmpty
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text('Примерно', style: t.titleMedium),
                            const Spacer(),
                            Text(
                              '${c.estimate}',
                              key: const Key('cart-total'),
                              style: t.titleLarge!.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        if (c.estimateNote.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2, bottom: 8),
                            child: Text(c.estimateNote, style: t.bodySmall),
                          ),
                        FilledButton(
                          key: const Key('checkout'),
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: () async {
                            final auth = widget.cart.auth;
                            if (auth != null && !auth.signedIn) {
                              final ok = await openLogin(context, auth, reason: 'Чтобы оформить заказ, войдите');
                              if (!ok || !context.mounted) return;
                            }
                            if (!widget.cart.canCheckout) {
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  const SnackBar(content: Text('Оформление заказа скоро появится в приложении')),
                                );
                              return;
                            }
                            await Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => CheckoutScreen(cart: widget.cart)));
                          },
                          child: const Text('Перейти к оформлению'),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({required this.line, required this.onQuantity, required this.onRemove});

  final CartLine line;
  final ValueChanged<int> onQuantity;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final v = line.variant;
    final max = v.stock.maxOrderQuantity ?? 999;
    final problem = line.problem;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwatchDot(swatch: v.swatch, size: 44, available: v.stock.available),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(v.name ?? v.id, style: t.bodyLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text('${v.price.current} ${v.price.unitLabel ?? ''}'.trim(), style: t.bodySmall),
                if (problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(problemText(problem), style: t.bodySmall!.copyWith(color: Hw.errorText)),
                  ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: line.quantity > 1 ? () => onQuantity(line.quantity - 1) : null,
                      icon: const Icon(Icons.remove, size: 18),
                    ),
                    SizedBox(
                      width: 36,
                      child: Text('${line.quantity}', textAlign: TextAlign.center, style: t.titleMedium),
                    ),
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: line.quantity < max ? () => onQuantity(line.quantity + 1) : null,
                      icon: const Icon(Icons.add, size: 18),
                    ),
                    const Spacer(),
                    Text('${line.lineEstimate}', style: t.titleMedium!.copyWith(fontWeight: FontWeight.w600)),
                  ],
                ),
              ],
            ),
          ),
          IconButton(tooltip: 'Убрать из корзины', onPressed: onRemove, icon: const Icon(Icons.close)),
        ],
      ),
    );
  }
}
