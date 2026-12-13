import 'package:flutter/foundation.dart';

import '../models.dart';
import 'auth_controller.dart';
import 'cart_repository.dart';
import 'checkout_repository.dart';

/// App-wide cart state: the screens listen to it, the badge shows [Cart.itemCount].
class CartController extends ChangeNotifier {
  CartController(this._repo, {this.auth, this.checkout, this._checkoutOn}) {
    // Sign-in merges the guest cart on the server, sign-out shows the guest cart again.
    auth?.addListener(_onAuthChanged);
  }

  final CartRepository _repo;

  /// The session; null in builds or tests without sign-in.
  final AuthController? auth;
  bool _wasSignedIn = false;

  /// Order placement and history; null in builds without it.
  final CheckoutRepository? checkout;
  final bool Function()? _checkoutOn;

  /// Checkout is switched on remotely (flag "checkout"), so a broken flow can be hidden without a build.
  bool get canCheckout => checkout != null && (_checkoutOn?.call() ?? true);

  void _onAuthChanged() {
    final now = auth!.signedIn;
    if (now != _wasSignedIn) {
      _wasSignedIn = now;
      load();
    }
  }

  @override
  void dispose() {
    auth?.removeListener(_onAuthChanged);
    super.dispose();
  }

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
