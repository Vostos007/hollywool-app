import 'package:flutter/foundation.dart';

import '../models.dart';
import 'cart_repository.dart';

/// App-wide cart state: the screens listen to it, the badge shows [Cart.itemCount].
class CartController extends ChangeNotifier {
  CartController(this._repo);

  final CartRepository _repo;

  Cart cart = Cart.empty;
  bool busy = false;
  Object? error;

  Future<void> _run(Future<Cart> Function() op) async {
    busy = true;
    notifyListeners();
    try {
      cart = await op();
      error = null;
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Safe at app start: a failure leaves an empty cart and keeps the app working.
  Future<void> load() async {
    try {
      await _run(_repo.get);
    } catch (_) {}
  }

  Future<void> add(Variant variant, int quantity) => _run(() => _repo.add(variant, quantity));

  Future<void> setQuantity(String variantId, int quantity) => _run(() => _repo.setQuantity(variantId, quantity));

  Future<void> remove(String variantId) => _run(() => _repo.remove(variantId));
}
