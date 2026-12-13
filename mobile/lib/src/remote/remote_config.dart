import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config.dart';

/// Remote config from GET /v1/config: feature flags (kill switches) and the minimal supported version.
///
/// A risky feature checks [isOn] and stays hidden while its flag is off; the flag is switched on
/// the server (HW_FEATURES) without a new build. When this build is older than
/// [minSupportedVersion], [updateRequired] turns on and the app shows the "please update" screen.
///
/// Errors never break the app: without an answer the last known values (or defaults) stay.
class RemoteConfig extends ChangeNotifier {
  RemoteConfig({
    String baseUrl = AppConfig.apiBaseUrl,
    http.Client? client,
    String? platform,
    this.appVersion = AppConfig.versionName,
  }) : _base = baseUrl.isEmpty ? null : Uri.parse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/'),
       _client = client ?? http.Client(),
       platform = platform ?? (!kIsWeb && Platform.isIOS ? 'ios' : 'android');

  final Uri? _base;
  final http.Client _client;
  final String platform;
  final String appVersion;

  Map<String, bool> _features = const {};
  String? minSupportedVersion;
  String? latestVersion;
  bool _busy = false;

  /// Off in demo mode (no server): flags keep their defaults, no forced update.
  bool get enabled => _base != null;

  /// Unknown flags are [fallback] (off by default): a feature stays hidden until the server says so.
  bool isOn(String name, {bool fallback = false}) => _features[name] ?? fallback;

  Map<String, bool> get features => Map.unmodifiable(_features);

  bool get updateRequired {
    final min = minSupportedVersion;
    return min != null && compareVersions(appVersion, min) < 0;
  }

  /// Safe to call on start and on every resume.
  Future<void> refresh() async {
    final base = _base;
    if (base == null || _busy) return;
    _busy = true;
    try {
      final uri = base.resolve('v1/config').replace(queryParameters: {'platform': platform, 'appVersion': appVersion});
      final res = await _client.get(uri, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final f = (j['features'] as Map<String, dynamic>?) ?? const {};
      _features = {
        for (final e in f.entries)
          if (e.value is bool) e.key: e.value as bool,
      };
      minSupportedVersion = j['minSupportedVersion'] as String?;
      latestVersion = j['latestVersion'] as String?;
      notifyListeners();
    } catch (_) {
      // Offline or a bad answer: keep the last known config.
    } finally {
      _busy = false;
    }
  }
}

/// Compares "1.2.10" with "1.10.0" numerically. Missing or non-numeric parts count as 0.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}
