import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/cart_controller.dart';
import '../data/cart_repository.dart';
import '../data/checkout_repository.dart';
import '../models.dart';
import '../monitoring/crash_reporting.dart';
import 'theme.dart';

// Checkout: the shop's quote → delivery, payment, recipient → order → payment page.
// Order history: list and details, reachable from the profile.

/// Opens the shop's payment page in the browser; the order stays in history if the customer leaves.
Future<void> openPayment(BuildContext context, String url) async {
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Не получилось открыть страницу оплаты. Заказ сохранён в «Мои заказы».')),
    );
  }
}

String _rub(Money m) => m.amountMinor == 0 ? 'Бесплатно' : m.format();

String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

/// The last recipient is remembered on the phone, so a repeat order is two taps.
const _recipientKey = 'checkout.recipient';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key, required this.cart, this.store});

  final CartController cart;

  /// Where the last recipient is kept; tests pass a memory store.
  final KeyValueStore? store;

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  CheckoutRepository get _repo => widget.cart.checkout!;
  KeyValueStore? _storeOrNull;

  /// The last recipient is a convenience: no storage (tests, a broken keychain) must not block an order.
  Future<void> _remember(Future<void> Function(KeyValueStore s) op) async {
    try {
      await op(_storeOrNull ??= widget.store ?? PrefsStore());
    } catch (_) {}
  }

  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _comment = TextEditingController();

  Quote? _quote;
  Object? _loadError;
  bool _loading = true;
  bool _placing = false;
  String? _deliveryId;
  String? _paymentId;
  List<String> _problems = const [];

  /// One key per order attempt: kept across retries after a lost connection, so the shop never
  /// gets the same order twice; dropped once the server has answered.
  String? _attemptKey;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreRecipient());
    unawaited(_loadQuote());
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _comment.dispose();
    super.dispose();
  }

  Future<void> _restoreRecipient() => _remember((store) async {
    final raw = await store.read(_recipientKey);
    if (raw == null || !mounted) return;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    if (_name.text.isEmpty) _name.text = j['name'] as String? ?? '';
    if (_phone.text.isEmpty) _phone.text = j['phone'] as String? ?? '';
  });

  Future<void> _loadQuote() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final q = await _repo.quote();
      if (!mounted) return;
      setState(() {
        _quote = q;
        _problems = const [];
        // Keep the customer's choice when it is still offered.
        if (!q.deliveryOptions.any((d) => d.id == _deliveryId)) _deliveryId = q.deliveryOptions.firstOrNull?.id;
        if (!q.paymentOptions.any((p) => p.id == _paymentId)) _paymentId = q.paymentOptions.firstOrNull?.id;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e;
        _problems = e is CheckoutException ? e.problems : const [];
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _place() async {
    final q = _quote;
    if (q == null || _placing || !_form.currentState!.validate()) return;
    if (_deliveryId == null || _paymentId == null) return;
    final key = _attemptKey ??= newIdempotencyKey();
    setState(() => _placing = true);
    try {
      final order = await _repo.createOrder(
        quote: q,
        deliveryId: _deliveryId!,
        paymentId: _paymentId!,
        recipient: Recipient(name: _name.text.trim(), phone: _phone.text.trim()),
        comment: _comment.text,
        idempotencyKey: key,
      );
      _attemptKey = null;
      final saved = jsonEncode({'name': _name.text.trim(), 'phone': _phone.text.trim()});
      unawaited(_remember((store) => store.write(_recipientKey, saved)));
      unawaited(widget.cart.load()); // the ordered lines left the cart
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => OrderDoneScreen(order: order, cart: widget.cart),
        ),
      );
    } on CheckoutException catch (e) {
      _attemptKey = null; // the server answered: a new attempt is a new order
      if (!mounted) return;
      setState(() => _problems = e.problems);
      _say(e.message);
      if (e.requote) await _loadQuote();
    } catch (e, st) {
      unawaited(CrashReporting.reportError(e, st, message: 'checkout: order without a clear answer'));
      // No clear answer (network, a gateway error): the order may exist. Keep the key, so a retry
      // returns that order instead of placing a second one.
      if (!mounted) return;
      _say(
        e is SocketException || e is TimeoutException || e is http.ClientException
            ? 'Нет связи с магазином. Нажмите ещё раз — второй заказ не появится.'
            : 'Не получилось: $e. Нажмите ещё раз — второй заказ не появится.',
      );
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final q = _quote;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Оформление'),
        bottom: _loading && q != null
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: q == null ? (_loading ? const Center(child: CircularProgressIndicator()) : _errorView()) : _body(q),
      bottomNavigationBar: q == null ? null : _footer(q),
    );
  }

  Widget _errorView() {
    final t = Theme.of(context).textTheme;
    final e = _loadError;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Hw.s5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              e is CheckoutException ? e.message : 'Не получилось связаться с магазином',
              key: const Key('checkout-error'),
              style: t.titleMedium,
              textAlign: TextAlign.center,
            ),
            for (final p in _problems)
              Padding(
                padding: const EdgeInsets.only(top: Hw.s2),
                child: Text(p, textAlign: TextAlign.center),
              ),
            const SizedBox(height: Hw.s4),
            OutlinedButton(onPressed: _loadQuote, child: const Text('Попробовать ещё раз')),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Hw.s3, Hw.s3, Hw.s3, Hw.s2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: t.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: Hw.s2),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _body(Quote q) {
    final t = Theme.of(context).textTheme;
    final names = {for (final l in widget.cart.cart.lines) l.variant.id: l.variant.name ?? l.variant.id};
    return Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(Hw.s3),
        children: [
          if (_problems.isNotEmpty)
            Container(
              key: const Key('checkout-problems'),
              margin: const EdgeInsets.only(bottom: Hw.s3),
              padding: const EdgeInsets.all(Hw.s3),
              decoration: BoxDecoration(color: Hw.errorBg, borderRadius: BorderRadius.circular(Hw.rCard)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final p in _problems) Text(p, style: t.bodyMedium!.copyWith(color: Hw.errorText))],
              ),
            ),
          _section('Состав заказа', [
            for (final l in q.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Hw.s1),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        '${names[l.variantId] ?? 'Товар'} × ${l.quantity}',
                        style: t.bodyMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: Hw.s2),
                    Text(l.total.format(), style: t.bodyMedium),
                  ],
                ),
              ),
          ]),
          const SizedBox(height: Hw.s3),
          _section('Получение', [
            RadioGroup<String>(
              groupValue: _deliveryId,
              onChanged: (v) => setState(() => _deliveryId = v),
              child: Column(
                children: [
                  for (final d in q.deliveryOptions)
                    RadioListTile<String>(
                      key: Key('delivery-${d.id}'),
                      value: d.id,
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      horizontalTitleGap: Hw.s1,
                      title: Text(d.name),
                      subtitle: Text([_rub(d.price), if (d.period != null) d.period!].join(' · ')),
                    ),
                ],
              ),
            ),
          ]),
          const SizedBox(height: Hw.s3),
          _section('Оплата', [
            RadioGroup<String>(
              groupValue: _paymentId,
              onChanged: (v) => setState(() => _paymentId = v),
              child: Column(
                children: [
                  for (final p in q.paymentOptions)
                    RadioListTile<String>(
                      key: Key('payment-${p.id}'),
                      value: p.id,
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      horizontalTitleGap: Hw.s1,
                      title: Text(p.name),
                    ),
                ],
              ),
            ),
            if (q.paymentOptions.any((p) => p.id == _paymentId && p.kind == 'card_online'))
              Padding(
                padding: const EdgeInsets.only(bottom: Hw.s2),
                child: Text(
                  'После оформления откроется страница оплаты магазина.',
                  style: t.bodySmall!.copyWith(color: Hw.muted),
                ),
              ),
          ]),
          const SizedBox(height: Hw.s3),
          _section('Получатель', [
            TextFormField(
              key: const Key('recipient-name'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              decoration: const InputDecoration(labelText: 'Имя и фамилия'),
              validator: (v) => (v ?? '').trim().length < 2 ? 'Как к вам обращаться?' : null,
            ),
            const SizedBox(height: Hw.s3),
            TextFormField(
              key: const Key('recipient-phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.telephoneNumber],
              decoration: const InputDecoration(labelText: 'Телефон', hintText: '+7 900 000-00-00'),
              validator: (v) => isRussianPhone(v ?? '') ? null : 'Нужен номер вида +7 900 000-00-00',
            ),
            const SizedBox(height: Hw.s3),
            TextFormField(
              key: const Key('order-comment'),
              controller: _comment,
              maxLines: 2,
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Комментарий к заказу (необязательно)'),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _footer(Quote q) {
    final t = Theme.of(context).textTheme;
    final delivery = q.deliveryOptions.where((d) => d.id == _deliveryId).firstOrNull;
    // itemsTotal is after discounts; the shop's total may already hold a default delivery, so the
    // sum is built from the goods and the delivery the customer picked.
    final total = Money(q.itemsTotal.amountMinor + (delivery?.price.amountMinor ?? 0));
    Widget row(String label, String value, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          Text(label, style: style ?? t.bodyMedium),
          const Spacer(),
          Text(value, style: style ?? t.bodyMedium),
        ],
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row('Товары', Money(q.itemsTotal.amountMinor + q.discountTotal.amountMinor).format()),
            if (q.discountTotal.amountMinor > 0) row('Скидка', '−${q.discountTotal.format()}'),
            if (delivery != null) row('Доставка', _rub(delivery.price)),
            row('Итого', total.format(), style: t.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: Hw.s2),
            FilledButton(
              key: const Key('place-order'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _placing || _loading ? null : _place,
              child: _placing
                  ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                  : const Text('Оформить заказ'),
            ),
          ],
        ),
      ),
    );
  }
}

/// +7 / 8 and ten digits, spaces, dashes and brackets allowed (the BFF normalizes the same way).
bool isRussianPhone(String s) {
  final d = s.replaceAll(RegExp(r'[\s\-()]'), '');
  return RegExp(r'^(?:(?:\+7|8|7)\d{10}|9\d{9})$').hasMatch(d);
}

class OrderDoneScreen extends StatelessWidget {
  const OrderDoneScreen({super.key, required this.order, required this.cart});

  final Order order;
  final CartController cart;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final pay = order.paymentUrl;
    return Scaffold(
      appBar: AppBar(title: const Text('Заказ оформлен')),
      body: ListView(
        padding: const EdgeInsets.all(Hw.s4),
        children: [
          const Icon(Icons.check_circle_outline, size: 64, color: Hw.olive),
          const SizedBox(height: Hw.s3),
          Text(
            'Спасибо! Заказ № ${order.number}',
            key: const Key('order-number'),
            style: t.headlineSmall!.copyWith(fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Hw.s2),
          Text(
            pay != null
                ? 'Осталось оплатить ${order.total.format()}. Если закроете страницу оплаты, вернуться к ней можно из «Мои заказы».'
                : 'Сумма ${order.total.format()}. Мы напишем на почту, когда заказ будет готов.',
            style: t.bodyLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Hw.s5),
          if (pay != null) ...[
            FilledButton(
              key: const Key('pay'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () => openPayment(context, pay),
              child: Text('Оплатить ${order.total.format()}'),
            ),
            const SizedBox(height: Hw.s3),
          ],
          OutlinedButton(
            key: const Key('to-orders'),
            onPressed: () =>
                Navigator.of(context)
                    .pushReplacement(MaterialPageRoute<void>(builder: (_) => OrdersScreen(repository: cart.checkout!))),
            child: const Text('Мои заказы'),
          ),
          const SizedBox(height: Hw.s2),
          TextButton(
            onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
            child: const Text('Вернуться в каталог'),
          ),
        ],
      ),
    );
  }
}

Color _statusColor(OrderStatus s) => switch (s) {
  OrderStatus.awaitingPayment => Hw.terracotta,
  OrderStatus.cancelled => Hw.muted,
  OrderStatus.delivered || OrderStatus.readyForPickup || OrderStatus.paid => Hw.olive,
  _ => Hw.brown,
};

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final c = _statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: c),
        borderRadius: BorderRadius.circular(Hw.rButton),
      ),
      child: Text(status.label, style: Theme.of(context).textTheme.labelMedium!.copyWith(color: c)),
    );
  }
}

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, required this.repository});

  final CheckoutRepository repository;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  final List<Order> _items = [];
  String? _cursor;
  bool _loading = false;
  bool _done = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_more());
  }

  Future<void> _more({bool reset = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (page, next) = await widget.repository.orders(cursor: reset ? null : _cursor);
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page);
        _cursor = next;
        _done = next == null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget body;
    if (_items.isEmpty && _loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_items.isEmpty && _error != null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$_error', textAlign: TextAlign.center),
            const SizedBox(height: Hw.s3),
            OutlinedButton(onPressed: () => _more(reset: true), child: const Text('Попробовать ещё раз')),
          ],
        ),
      );
    } else if (_items.isEmpty) {
      body = Center(
        child: Text('Заказов пока нет', key: const Key('orders-empty'), style: t.titleMedium),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => _more(reset: true),
        child: ListView.separated(
          padding: const EdgeInsets.all(Hw.s3),
          itemCount: _items.length + (_done ? 0 : 1),
          separatorBuilder: (_, _) => const SizedBox(height: Hw.s2),
          itemBuilder: (context, i) {
            if (i == _items.length) {
              if (!_loading && _error == null) WidgetsBinding.instance.addPostFrameCallback((_) => _more());
              return const Padding(
                padding: EdgeInsets.all(Hw.s3),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final o = _items[i];
            return Card(
              child: ListTile(
                key: Key('order-${o.id}'),
                title: Text('Заказ № ${o.number}', style: t.titleSmall!.copyWith(fontWeight: FontWeight.w700)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: Hw.s1),
                  child: Text(
                    [if (o.createdAt != null) _date(o.createdAt!), o.total.format()].join(' · '),
                    style: t.bodyMedium,
                  ),
                ),
                trailing: _StatusChip(o.status),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => OrderScreen(repository: widget.repository, orderId: o.id),
                  ),
                ),
              ),
            );
          },
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Мои заказы')),
      body: body,
    );
  }
}

class OrderScreen extends StatefulWidget {
  const OrderScreen({super.key, required this.repository, required this.orderId});

  final CheckoutRepository repository;
  final String orderId;

  @override
  State<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends State<OrderScreen> {
  late Future<Order> _order = widget.repository.order(widget.orderId);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return FutureBuilder<Order>(
      future: _order,
      builder: (context, snap) {
        final o = snap.data;
        return Scaffold(
          appBar: AppBar(title: Text(o == null ? 'Заказ' : 'Заказ № ${o.number}')),
          body: switch (snap) {
            AsyncSnapshot(hasError: true) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${snap.error}', textAlign: TextAlign.center),
                  const SizedBox(height: Hw.s3),
                  OutlinedButton(
                    onPressed: () => setState(() => _order = widget.repository.order(widget.orderId)),
                    child: const Text('Попробовать ещё раз'),
                  ),
                ],
              ),
            ),
            _ when o == null => const Center(child: CircularProgressIndicator()),
            _ => ListView(
              padding: const EdgeInsets.all(Hw.s3),
              children: [
                Row(
                  children: [
                    _StatusChip(o.status),
                    const Spacer(),
                    if (o.createdAt != null) Text(_date(o.createdAt!), style: t.bodyMedium!.copyWith(color: Hw.muted)),
                  ],
                ),
                const SizedBox(height: Hw.s3),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(Hw.s3),
                    child: Column(
                      children: [
                        for (final l in o.lines)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: Hw.s1),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: Text('${l.name} × ${l.quantity}', style: t.bodyMedium)),
                                const SizedBox(width: Hw.s2),
                                Text(l.total.format(), style: t.bodyMedium),
                              ],
                            ),
                          ),
                        if (o.lines.isNotEmpty) const Divider(height: Hw.s4),
                        Row(
                          children: [
                            Text('Итого', style: t.titleMedium),
                            const Spacer(),
                            Text(o.total.format(), style: t.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (o.paymentUrl != null && o.status == OrderStatus.awaitingPayment) ...[
                  const SizedBox(height: Hw.s4),
                  FilledButton(
                    key: const Key('pay'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: () => openPayment(context, o.paymentUrl!),
                    child: Text('Оплатить ${o.total.format()}'),
                  ),
                ],
              ],
            ),
          },
        );
      },
    );
  }
}
