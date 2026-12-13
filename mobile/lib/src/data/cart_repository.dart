import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'auth_controller.dart';
import 'catalog_repository.dart';

/// Small persistent key-value storage (the cart id, the demo cart). In tests: [MemoryStore].
abstract interface class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class PrefsStore implements KeyValueStore {
  final _prefs = SharedPreferencesAsync();

  @override
  Future<String?> read(String key) => _prefs.getString(key);

  @override
  Future<void> write(String key, String? value) => value == null ? _prefs.remove(key) : _prefs.setString(key, value);
}

class MemoryStore implements KeyValueStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async => value == null ? values.remove(key) : values[key] = value;
}

/// Cart operations. Two implementations: the BFF (contract /v1/cart) and a local cart for demo builds.
abstract interface class CartRepository {
  Future<Cart> get();

  Future<Cart> add(Variant variant, int quantity);

  Future<Cart> setQuantity(String variantId, int quantity);

  Future<Cart> remove(String variantId);
}

const _cartIdKey = 'cart.id';

/// Guest cart on the BFF: the server issues the id (X-Cart-Id), the app keeps it between launches.
class ApiCartRepository implements CartRepository {
  ApiCartRepository(String baseUrl, {http.Client? client, KeyValueStore? store, this.tokens})
    : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
      _client = client ?? http.Client(),
      _store = store ?? PrefsStore();

  final Uri _base;
  final http.Client _client;
  final KeyValueStore _store;

  /// Signed-in customers use their account cart (bearer); guests the stored cart id.
  final TokenSource? tokens;

  /// The guest cart id kept on the phone (merged into the account at sign-in).
  Future<String?> guestCartId() => _store.read(_cartIdKey);

  Future<Cart> _send(String method, String path, [Object? body]) async {
    final token = await tokens?.accessToken();
    final id = token == null ? await _store.read(_cartIdKey) : null;
    final req = http.Request(method, _base.resolve(path))
      ..headers.addAll({
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        'X-Cart-Id': ?id,
        if (token != null) 'Authorization': 'Bearer $token',
      });
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 15)));
    final json = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    if (res.statusCode == 401 && token != null) {
      await tokens!.sessionLost(); // the cart reloads as a guest cart
    }
    if (res.statusCode != 200) {
      throw ApiException(res.statusCode, (json['detail'] as String?) ?? (json['title'] as String?) ?? '');
    }
    final cart = Cart.fromJson(json);
    if (token != null) {
      if (await _store.read(_cartIdKey) != null) await _store.write(_cartIdKey, null); // merged at sign-in
    } else if (cart.id != id && cart.lines.isNotEmpty) {
      await _store.write(_cartIdKey, cart.id);
    }
    return cart;
  }

  @override
  Future<Cart> get() => _send('GET', 'v1/cart');

  @override
  Future<Cart> add(Variant variant, int quantity) => _send('POST', 'v1/cart/items', {
    'items': [
      {'variantId': variant.id, 'quantity': quantity},
    ],
  });

  @override
  Future<Cart> setQuantity(String variantId, int quantity) =>
      _send('PATCH', 'v1/cart/items/${Uri.encodeComponent(variantId)}', {'quantity': quantity});

  @override
  Future<Cart> remove(String variantId) => _send('DELETE', 'v1/cart/items/${Uri.encodeComponent(variantId)}');
}

/// Cart kept on the phone for builds without a server. Prices and stock are read from the demo
/// catalog each time, the same rules as the BFF (lib/src/cart in bff).
class LocalCartRepository implements CartRepository {
  LocalCartRepository(this._catalog, {KeyValueStore? store}) : _store = store ?? PrefsStore();

  static const maxQuantity = 999;
  static const _key = 'cart.local';
  static const note = 'Итог со скидками, подарками и бонусами покажем при оформлении';

  final CatalogRepository _catalog;
  final KeyValueStore _store;

  Future<List<Json>> _lines() async {
    final raw = await _store.read(_key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).cast<Json>();
    } catch (_) {
      return [];
    }
  }

  Future<Cart> _save(List<Json> lines) async {
    await _store.write(_key, lines.isEmpty ? null : jsonEncode(lines));
    return _view(lines);
  }

  Future<Cart> _view(List<Json> stored) async {
    final lines = <CartLine>[];
    var total = 0;
    for (final s in stored) {
      Variant? v;
      try {
        final p = await _catalog.product(s['productId'] as String);
        v = p.variants.where((x) => x.id == s['variantId']).firstOrNull;
      } on NotFoundException {
        v = null;
      }
      if (v == null) continue; // left the catalog
      final qty = (s['quantity'] as num).toInt();
      final sum = v.price.current.amountMinor * qty;
      final problem = v.discontinued
          ? CartProblem.discontinued
          : !v.stock.available
          ? CartProblem.outOfStock
          : (v.stock.quantity != null && v.stock.quantity! < qty) ||
                (v.stock.maxOrderQuantity != null && v.stock.maxOrderQuantity! < qty)
          ? CartProblem.notEnoughStock
          : null;
      if (problem == null) total += sum;
      lines.add(CartLine(variant: v, quantity: qty, lineEstimate: Money(sum), problem: problem));
    }
    return Cart(id: 'local', lines: lines, estimate: Money(total), estimateNote: note);
  }

  @override
  Future<Cart> get() async => _view(await _lines());

  @override
  Future<Cart> add(Variant variant, int quantity) async {
    final lines = await _lines();
    final i = lines.indexWhere((l) => l['variantId'] == variant.id);
    if (i >= 0) {
      final q = (lines[i]['quantity'] as num).toInt() + quantity;
      lines[i] = {...lines[i], 'quantity': q > maxQuantity ? maxQuantity : q};
    } else {
      lines.add({'variantId': variant.id, 'productId': variant.productId, 'quantity': quantity});
    }
    return _save(lines);
  }

  @override
  Future<Cart> setQuantity(String variantId, int quantity) async {
    final lines = await _lines();
    for (var i = 0; i < lines.length; i++) {
      if (lines[i]['variantId'] == variantId) lines[i] = {...lines[i], 'quantity': quantity.clamp(1, maxQuantity)};
    }
    return _save(lines);
  }

  @override
  Future<Cart> remove(String variantId) async =>
      _save((await _lines()).where((l) => l['variantId'] != variantId).toList());
}
