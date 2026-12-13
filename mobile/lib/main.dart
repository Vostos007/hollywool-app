import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'src/config.dart';
import 'src/data/api_repository.dart';
import 'src/data/catalog_repository.dart';
import 'src/data/demo_repository.dart';
import 'src/ui/catalog_screen.dart';
import 'src/ui/theme.dart';
import 'src/update/update_banner.dart';
import 'src/update/updater.dart';

void main() {
  final CatalogRepository repository = AppConfig.demoMode
      ? DemoCatalogRepository()
      : ApiCatalogRepository(AppConfig.apiBaseUrl);
  runApp(HollywoolApp(repository: repository, updater: Updater()));
}

class HollywoolApp extends StatefulWidget {
  const HollywoolApp({super.key, required this.repository, required this.updater});

  final CatalogRepository repository;
  final Updater updater;

  @override
  State<HollywoolApp> createState() => _HollywoolAppState();
}

class _HollywoolAppState extends State<HollywoolApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.updater.check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(widget.updater.onResume());
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hollywool',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: CatalogScreen(
        repository: widget.repository,
        banner: widget.updater.enabled ? UpdateBanner(updater: widget.updater) : null,
        updater: widget.updater,
      ),
    );
  }
}
