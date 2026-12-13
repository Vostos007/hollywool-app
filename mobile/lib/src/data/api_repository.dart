import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'catalog_repository.dart';

/// Talks to the BFF over the contract in contracts/mobile-api/openapi.yaml.
class ApiCatalogRepository implements CatalogRepository {
  ApiCatalogRepository(String baseUrl, {http.Client? client})
    : _base = Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
      _client = client ?? http.Client();

  final Uri _base;
  final http.Client _client;

  Future<Json> _get(String path, [Map<String, String>? params]) async {
    final uri = _base.resolve(path).replace(queryParameters: params?.isEmpty ?? true ? null : params);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 15));
    if (res.statusCode == 404) throw NotFoundException(path);
    if (res.statusCode != 200) {
      var message = res.reasonPhrase ?? '';
      try {
        message = ((jsonDecode(utf8.decode(res.bodyBytes)) as Json)['detail'] as String?) ?? message;
      } catch (_) {}
      throw ApiException(res.statusCode, message);
    }
    return jsonDecode(utf8.decode(res.bodyBytes)) as Json;
  }

  @override
  Future<List<Section>> sections() async {
    final body = await _get('v1/catalog/sections');
    return (body['items'] as List).cast<Json>().map(Section.fromJson).toList();
  }

  @override
  Future<ProductPage> products(CatalogQuery query, {String? cursor, int limit = 24}) async {
    final params = <String, String>{
      'sort': query.sort.apiValue,
      'limit': '$limit',
      'cursor': ?cursor,
      if (query.inStock) 'inStock': 'true',
      for (final e in query.filters.entries)
        if (e.value.isNotEmpty) 'filter[${e.key}]': e.value.join(','),
    };
    final q = query.query?.trim() ?? '';
    if (q.isNotEmpty) {
      params['q'] = q;
      return ProductPage.fromJson(await _get('v1/search', params));
    }
    if (query.section != null) params['section'] = query.section!;
    return ProductPage.fromJson(await _get('v1/catalog/products', params));
  }

  @override
  Future<Product> product(String idOrSlug) async =>
      Product.fromJson(await _get('v1/catalog/products/${Uri.encodeComponent(idOrSlug)}'));
}
