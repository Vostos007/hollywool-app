import 'dart:convert';
import 'dart:io';

import 'package:hollywool/src/data/demo_repository.dart';
import 'package:hollywool/src/models.dart';

Json? _catalog;

/// The same bundled demo catalog the app ships with.
Json demoCatalogJson() => _catalog ??= jsonDecode(File('assets/demo/catalog.json').readAsStringSync()) as Json;

DemoCatalogRepository demoRepository() => DemoCatalogRepository.fromJson(demoCatalogJson());
