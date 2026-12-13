import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'src/config.dart';
import 'src/data/api_repository.dart';
import 'src/data/auth_controller.dart';
import 'src/data/auth_repository.dart';
import 'src/data/cart_controller.dart';
import 'src/data/cart_repository.dart';
import 'src/data/catalog_repository.dart';
import 'src/data/checkout_repository.dart';
import 'src/data/demo_repository.dart';
import 'src/monitoring/crash_reporting.dart';
import 'src/remote/force_update_screen.dart';
import 'src/remote/remote_config.dart';
import 'src/ui/catalog_screen.dart';
import 'src/ui/theme.dart';
import 'src/update/update_banner.dart';
import 'src/update/updater.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(CrashReporting.start());
  final CatalogRepository repository = AppConfig.demoMode
      ? DemoCatalogRepository()
      : ApiCatalogRepository(AppConfig.apiBaseUrl);
  late final ApiCartRepository apiCarts;
  final auth = AuthController(
    AppConfig.demoMode ? DemoAuthRepository() : ApiAuthRepository(AppConfig.apiBaseUrl),
    guestCartId: AppConfig.demoMode ? null : () => apiCarts.guestCartId(),
  );
  final CartRepository carts = AppConfig.demoMode
      ? LocalCartRepository(repository)
      : apiCarts = ApiCartRepository(AppConfig.apiBaseUrl, tokens: auth);
  final remoteConfig = RemoteConfig();
  final CheckoutRepository checkout = AppConfig.demoMode
      ? DemoCheckoutRepository(carts)
      : ApiCheckoutRepository(AppConfig.apiBaseUrl, tokens: auth);
  runApp(
    HollywoolApp(
      repository: repository,
      updater: Updater(),
      cart: CartController(
        carts,
        auth: auth,
        checkout: checkout,
        // The demo build has no server flags; it shows the whole flow on the phone.
        checkoutOn: () => AppConfig.demoMode || remoteConfig.isOn('checkout'),
      ),
      remoteConfig: remoteConfig,
    ),
  );
}

class HollywoolApp extends StatefulWidget {
  const HollywoolApp({
    super.key,
    required this.repository,
    required this.updater,
    required this.cart,
    this.remoteConfig,
  });

  final CatalogRepository repository;
  final Updater updater;
  final CartController cart;

  /// Feature flags and the minimal supported version (GET /v1/config). Null: defaults, never forced.
  final RemoteConfig? remoteConfig;

  @override
  State<HollywoolApp> createState() => _HollywoolAppState();
}

class _HollywoolAppState extends State<HollywoolApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.updater.check());
    unawaited(widget.remoteConfig?.refresh() ?? Future<void>.value());
    unawaited(widget.cart.auth?.restore() ?? Future<void>.value());
    unawaited(widget.cart.load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.updater.onResume());
      unawaited(widget.remoteConfig?.refresh() ?? Future<void>.value());
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hollywool',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      // The update gate wraps the whole navigator: screens already open (product, cart, profile)
      // are covered too when a resume refresh finds this version unsupported.
      builder: (context, child) => ListenableBuilder(
        listenable: widget.remoteConfig ?? Listenable.merge(const []),
        builder: (context, _) =>
            widget.remoteConfig?.updateRequired ?? false ? ForceUpdateScreen(updater: widget.updater) : child!,
      ),
      home: CatalogScreen(
        repository: widget.repository,
        banner: widget.updater.enabled ? UpdateBanner(updater: widget.updater) : null,
        updater: widget.updater,
        cart: widget.cart,
      ),
    );
  }
}
