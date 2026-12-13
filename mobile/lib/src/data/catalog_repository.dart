import '../models.dart';

/// Everything the catalog screens need. Two implementations: the BFF API and the bundled demo catalog.
abstract interface class CatalogRepository {
  Future<List<Section>> sections();

  Future<ProductPage> products(CatalogQuery query, {String? cursor, int limit = 24});

  Future<Product> product(String idOrSlug);
}

class NotFoundException implements Exception {
  const NotFoundException(this.what);
  final String what;

  @override
  String toString() => 'Не найдено: $what';
}

class ApiException implements Exception {
  const ApiException(this.status, this.message);
  final int status;
  final String message;

  @override
  String toString() => 'Ошибка сервера ($status): $message';
}
