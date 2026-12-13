import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'auth_controller.dart';
import 'cart_repository.dart';
import 'catalog_repository.dart';

// Checkout and order history (contract /v1/checkout/quote, /v1/orders). Prices, discounts and the
// shop's rules come from the site's engine through the BFF; the app only shows them.

class DeliveryOption {
  const DeliveryOption({required this.id, required this.service, required this.name, required this.price, this.period});

  factory DeliveryOption.fromJson(Json j) => DeliveryOption(
    id: j['id'] as String,
    service: j['service'] as String,
    name: j['name'] as String,
    price: Money.fromJson(j['price'] as Json),
    period: j['period'] as String?,
  );

  final String id;
  final String service;
  final String name;
  final Money price;
  final String? period;
}

class PaymentOption {
  const PaymentOption({required this.id, required this.kind, required this.name});

  factory PaymentOption.fromJson(Json j) =>
      PaymentOption(id: j['id'] as String, kind: j['kind'] as String, name: j['name'] as String);

  final String id;
  final String kind;
  final String name;
}

class QuoteLine {
  const QuoteLine({required this.variantId, required this.quantity, required this.total, this.discountName});

  factory QuoteLine.fromJson(Json j) => QuoteLine(
    variantId: j['variantId'] as String,
    quantity: (j['quantity'] as num).toInt(),
    total: Money.fromJson(j['total'] as Json),
    discountName: j['discountName'] as String?,
  );

  final String variantId;
  final int quantity;
  final Money total;
  final String? discountName;
}

class Quote {
  const Quote({
    required this.id,
    required this.lines,
    required this.itemsTotal,
    required this.discountTotal,
    required this.total,
    required this.deliveryOptions,
    required this.paymentOptions,
  });

  factory Quote.fromJson(Json j) => Quote(
    id: j['quoteId'] as String,
    lines: [for (final l in j['lines'] as List) QuoteLine.fromJson(l as Json)],
    itemsTotal: Money.fromJson(j['itemsTotal'] as Json),
    discountTotal: j['discountTotal'] is Map ? Money.fromJson(j['discountTotal'] as Json) : const Money(0),
    total: Money.fromJson(j['total'] as Json),
    deliveryOptions: [for (final d in j['deliveryOptions'] as List) DeliveryOption.fromJson(d as Json)],
    paymentOptions: [for (final p in j['paymentOptions'] as List) PaymentOption.fromJson(p as Json)],
  );

  final String id;
  final List<QuoteLine> lines;
  final Money itemsTotal;
  final Money discountTotal;
  final Money total;
  final List<DeliveryOption> deliveryOptions;
  final List<PaymentOption> paymentOptions;
}

class Recipient {
  const Recipient({required this.name, required this.phone, this.email});

  final String name;
  final String phone;
  final String? email;

  Json toJson() => {'name': name, 'phone': phone, if (email != null && email!.isNotEmpty) 'email': email};
}

enum OrderStatus {
  created('Оформлен'),
  awaitingPayment('Ждёт оплаты'),
  paid('Оплачен'),
  processing('Собираем'),
  shipped('Отправлен'),
  readyForPickup('Можно забирать'),
  delivered('Получен'),
  cancelled('Отменён');

  const OrderStatus(this.label);
  final String label;

  static OrderStatus parse(String s) => switch (s) {
    'awaiting_payment' => awaitingPayment,
    'paid' => paid,
    'processing' => processing,
    'shipped' => shipped,
    'ready_for_pickup' => readyForPickup,
    'delivered' => delivered,
    'cancelled' => cancelled,
    _ => created,
  };
}

class OrderLine {
  const OrderLine({required this.name, required this.quantity, required this.total});

  final String name;
  final int quantity;
  final Money total;
}

class Order {
  const Order({
    required this.id,
    required this.number,
    required this.status,
    required this.total,
    this.createdAt,
    this.itemCount,
    this.lines = const [],
    this.paymentUrl,
  });

  factory Order.fromJson(Json j) {
    final created = DateTime.tryParse(j['createdAt'] as String? ?? '');
    final action = j['paymentAction'] as Json?;
    return Order(
      id: j['id'] as String,
      number: j['number'] as String,
      status: OrderStatus.parse(j['status'] as String),
      total: Money.fromJson(j['total'] as Json),
      createdAt: created == null || created.year < 2000 ? null : created.toLocal(),
      itemCount: (j['itemCount'] as num?)?.toInt(),
      lines: [
        for (final l in (j['lines'] as List?) ?? const [])
          OrderLine(
            name: (l as Json)['name'] as String,
            quantity: (l['quantity'] as num).toInt(),
            total: Money.fromJson(l['total'] as Json),
          ),
      ],
      paymentUrl: action?['kind'] == 'open_url' ? action!['url'] as String? : null,
    );
  }

  final String id;
  final String number;
  final OrderStatus status;
  final Money total;
  final DateTime? createdAt;
  final int? itemCount;
  final List<OrderLine> lines;

  /// The shop's payment page while the order is not paid.
  final String? paymentUrl;
}

/// A refused checkout step with the shop's reasons for the customer.
class CheckoutException implements Exception {
  const CheckoutException(this.code, this.message, {this.problems = const []});

  final String code;
  final String message;
  final List<String> problems;

  /// Prices or the cart changed since the quote: quote again and show the new totals.
  bool get requote => code == 'checkout.quote_stale' || code == 'checkout.quote_expired';

  @override
  String toString() => problems.isNotEmpty ? problems.join('\n') : message;
}

abstract interface class CheckoutRepository {
  Future<Quote> quote({String? coupon});

  /// [idempotencyKey] stays the same for retries of one order: a retry never places a second order.
  Future<Order> createOrder({
    required Quote quote,
    required String deliveryId,
    required String paymentId,
    required Recipient recipient,
    String? comment,
    required String idempotencyKey,
  });

  Future<(List<Order>, String?)> orders({String? cursor});

  Future<Order> order(String id);
}

/// A random UUID v4 for Idempotency-Key.
String newIdempotencyKey() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

const _messages = {
  'checkout.cart_empty': 'Корзина пуста',
  'checkout.lines_unavailable': 'Часть товаров сейчас нельзя заказать',
  'checkout.quote_stale': 'Корзина изменилась — проверьте заказ ещё раз',
  'checkout.quote_expired': 'Цены могли измениться — проверьте заказ ещё раз',
  'checkout.rules': 'Заказ не подходит под правила магазина',
  'checkout.in_progress': 'Заказ уже оформляется, подождите немного',
  'checkout.shop_unavailable': 'Магазин не ответил, попробуйте ещё раз',
  'checkout.unavailable': 'Оформление временно недоступно',
  'order.not_found': 'Заказ не найден',
};

class ApiCheckoutRepository implements CheckoutRepository {
  ApiCheckoutRepository(String baseUrl, {required this.tokens, http.Client? client})
    : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
      _client = client ?? http.Client();

  final Uri _base;
  final http.Client _client;
  final TokenSource tokens;

  Future<Json> _send(String method, String path, {Object? body, Map<String, String>? headers}) async {
    final token = await tokens.accessToken();
    if (token == null) throw const CheckoutException('auth.session_invalid', 'Войдите, чтобы оформить заказ');
    final req = http.Request(method, _base.resolve(path))
      ..headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
        if (body != null) 'Content-Type': 'application/json',
        ...?headers,
      });
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 30)));
    final json = res.bodyBytes.isEmpty ? <String, dynamic>{} : jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
    if (res.statusCode == 401) {
      await tokens.sessionLost();
      throw const CheckoutException('auth.session_invalid', 'Сессия истекла, войдите снова');
    }
    final code = json['code'] as String? ?? '';
    final problems = [for (final p in (json['problems'] as List?) ?? const []) (p as Json)['message'] as String? ?? '']
        .where((m) => m.isNotEmpty)
        .toList();
    if (code.isNotEmpty) {
      throw CheckoutException(
        code,
        _messages[code] ?? (json['detail'] as String?) ?? 'Не получилось',
        problems: problems,
      );
    }
    throw ApiException(res.statusCode, (json['detail'] as String?) ?? (json['title'] as String?) ?? '');
  }

  @override
  Future<Quote> quote({String? coupon}) async => Quote.fromJson(
    await _send(
      'POST',
      'v1/checkout/quote',
      body: {
        'cartId': 'account', // the BFF uses the signed-in customer's cart
        'location': {'cityName': 'Санкт-Петербург'},
        if (coupon != null && coupon.isNotEmpty) 'coupon': coupon,
      },
    ),
  );

  @override
  Future<Order> createOrder({
    required Quote quote,
    required String deliveryId,
    required String paymentId,
    required Recipient recipient,
    String? comment,
    required String idempotencyKey,
  }) async {
    final j = await _send(
      'POST',
      'v1/orders',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {
        'quoteId': quote.id,
        'deliveryOptionId': deliveryId,
        'paymentOptionId': paymentId,
        'recipient': recipient.toJson(),
        if (comment != null && comment.trim().isNotEmpty) 'comment': comment.trim(),
      },
    );
    return Order.fromJson({...(j['order'] as Json), 'paymentAction': j['paymentAction']});
  }

  @override
  Future<(List<Order>, String?)> orders({String? cursor}) async {
    final j = await _send('GET', 'v1/orders${cursor == null ? '' : '?cursor=${Uri.encodeQueryComponent(cursor)}'}');
    return ([for (final o in j['items'] as List) Order.fromJson(o as Json)], j['nextCursor'] as String?);
  }

  @override
  Future<Order> order(String id) async => Order.fromJson(await _send('GET', 'v1/orders/${Uri.encodeComponent(id)}'));
}

/// Builds without a server: the same screens on the local cart; orders are kept on the phone and
/// nothing is paid or sent anywhere.
class DemoCheckoutRepository implements CheckoutRepository {
  DemoCheckoutRepository(this._cart, {KeyValueStore? store}) : _store = store ?? PrefsStore();

  static const _key = 'demo.orders';
  final CartRepository _cart;
  final KeyValueStore _store;

  @override
  Future<Quote> quote({String? coupon}) async {
    final c = await _cart.get();
    final ok = c.lines.where((l) => l.problem == null).toList();
    if (ok.isEmpty) throw const CheckoutException('checkout.cart_empty', 'Корзина пуста');
    return Quote(
      id: 'demo-${DateTime.now().millisecondsSinceEpoch}',
      lines: [for (final l in ok) QuoteLine(variantId: l.variant.id, quantity: l.quantity, total: l.lineEstimate)],
      itemsTotal: c.estimate,
      discountTotal: const Money(0),
      total: c.estimate,
      deliveryOptions: const [
        DeliveryOption(
          id: '2',
          service: 'store_pickup',
          name: 'Самовывоз из магазина, Санкт-Петербург',
          price: Money(0),
        ),
      ],
      paymentOptions: const [PaymentOption(id: '1', kind: 'on_receipt', name: 'При получении (демо)')],
    );
  }

  Future<List<Json>> _saved() async {
    final raw = await _store.read(_key);
    return raw == null ? [] : (jsonDecode(raw) as List).cast<Json>();
  }

  @override
  Future<Order> createOrder({
    required Quote quote,
    required String deliveryId,
    required String paymentId,
    required Recipient recipient,
    String? comment,
    required String idempotencyKey,
  }) async {
    final saved = await _saved();
    final same = saved.where((o) => o['key'] == idempotencyKey).firstOrNull;
    if (same != null) return Order.fromJson(same);
    final names = {for (final l in (await _cart.get()).lines) l.variant.id: l.variant.name ?? l.variant.id};
    final n = 1000 + saved.length + 1;
    final o = {
      'key': idempotencyKey,
      'id': '$n',
      'number': 'Д-$n',
      'status': 'created',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'total': {'amountMinor': quote.total.amountMinor, 'currency': 'RUB'},
      'itemCount': quote.lines.fold<int>(0, (s, l) => s + l.quantity),
      'lines': [
        for (final l in quote.lines)
          {
            'name': names[l.variantId] ?? l.variantId,
            'quantity': l.quantity,
            'total': {'amountMinor': l.total.amountMinor, 'currency': 'RUB'},
          },
      ],
    };
    await _store.write(_key, jsonEncode([o, ...saved]));
    for (final l in quote.lines) {
      await _cart.remove(l.variantId);
    }
    return Order.fromJson(o);
  }

  @override
  Future<(List<Order>, String?)> orders({String? cursor}) async =>
      ([for (final o in await _saved()) Order.fromJson(o)], null);

  @override
  Future<Order> order(String id) async {
    final o = (await _saved()).where((o) => o['id'] == id).firstOrNull;
    if (o == null) throw const CheckoutException('order.not_found', 'Заказ не найден');
    return Order.fromJson(o);
  }
}
