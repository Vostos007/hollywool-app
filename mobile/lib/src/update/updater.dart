import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../config.dart';

/// What CI publishes next to every test APK (see .github/workflows/mobile.yml, job publish-test-build).
class UpdateManifest {
  const UpdateManifest({
    required this.build,
    required this.version,
    required this.apkUrl,
    required this.sha256,
    this.notes = '',
  });

  factory UpdateManifest.fromJson(Map<String, dynamic> j) => UpdateManifest(
    build: (j['build'] as num).toInt(),
    version: j['version'] as String,
    apkUrl: j['apkUrl'] as String,
    sha256: (j['sha256'] as String).toLowerCase(),
    notes: (j['notes'] as String?) ?? '',
  );

  final int build;
  final String version;
  final String apkUrl;
  final String sha256;
  final String notes;
}

enum UpdateStage { idle, available, downloading, readyToInstall, needsPermission, failed }

/// Self-update for the test APK ("direct" channel): check the manifest, download the APK,
/// verify its SHA-256, hand it to the Android installer. One tap for the user.
/// Store builds never enable this: the stores deliver updates themselves.
class Updater extends ChangeNotifier {
  Updater({
    http.Client? client,
    MethodChannel? channel,
    this.manifestUrl = AppConfig.updateManifestUrl,
    this.currentBuild = AppConfig.buildNumber,
    bool? enabled,
  }) : _client = client ?? http.Client(),
       _channel = channel ?? const MethodChannel('ru.hollywool.app/updater'),
       enabled = enabled ?? (manifestUrl.isNotEmpty && AppConfig.store == 'direct' && !kIsWeb && Platform.isAndroid);

  final http.Client _client;
  final MethodChannel _channel;
  final String manifestUrl;
  final int currentBuild;
  final bool enabled;

  UpdateStage stage = UpdateStage.idle;
  UpdateManifest? available;
  double progress = 0;
  String? error;
  String? _apkPath;
  bool _busy = false;

  /// For the "check for updates" button: a manual check is in progress.
  bool checking = false;

  /// When the manifest was last read successfully (null: never in this session).
  DateTime? lastChecked;

  /// The last check could not reach the manifest (offline, host blocked).
  bool lastCheckFailed = false;

  /// True when the last successful check found nothing newer than this build.
  bool get upToDate => lastChecked != null && stage == UpdateStage.idle && available == null;

  void _set(UpdateStage s) {
    stage = s;
    notifyListeners();
  }

  /// Safe to call often (app start, app resume): errors are swallowed, the app keeps working.
  /// [manual] is the "check for updates" button: it shows progress and the result.
  Future<void> check({bool manual = false}) async {
    if (!enabled || _busy || stage == UpdateStage.downloading) return;
    _busy = true;
    if (manual) {
      checking = true;
      notifyListeners();
    }
    try {
      final res = await _client
          .get(
            Uri.parse(manifestUrl).replace(
              // Manual checks bypass caches completely; automatic ones reuse a URL for a minute.
              queryParameters: {
                't': manual
                    ? '${DateTime.now().millisecondsSinceEpoch}'
                    : '${DateTime.now().millisecondsSinceEpoch ~/ 60000}',
              },
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) throw HttpException('manifest: HTTP ${res.statusCode}');
      final m = UpdateManifest.fromJson(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
      lastChecked = DateTime.now();
      lastCheckFailed = false;
      if (m.build > currentBuild && (available == null || m.build > available!.build)) {
        available = m;
        _apkPath = null;
        stage = UpdateStage.available;
      }
    } catch (_) {
      // Offline or the manifest host is unreachable: try again on the next resume.
      lastCheckFailed = true;
    } finally {
      _busy = false;
      checking = false;
      notifyListeners();
    }
  }

  Future<void> downloadAndInstall() async {
    final m = available;
    if (m == null) return;
    try {
      if (!await _channel.invokeMethod<bool>('canInstall').then((v) => v ?? false)) {
        _set(UpdateStage.needsPermission);
        await _channel.invokeMethod<void>('openInstallSettings');
        return;
      }
      if (_apkPath == null) {
        progress = 0;
        _set(UpdateStage.downloading);
        _apkPath = await _download(m);
      }
      _set(UpdateStage.readyToInstall);
      await _channel.invokeMethod<void>('install', {'path': _apkPath});
    } catch (e) {
      error = e is PlatformException ? (e.message ?? e.code) : '$e';
      _apkPath = null;
      _set(UpdateStage.failed);
    }
  }

  Future<String> _download(UpdateManifest m) async {
    final dir = await _channel.invokeMethod<String>('updatesDir');
    if (dir == null) throw StateError('no updates dir');
    final file = File('$dir/hollywool-${m.build}.apk');
    final req = http.Request('GET', Uri.parse(m.apkUrl));
    final res = await _client.send(req).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw HttpException('APK download failed: ${res.statusCode}');
    final total = res.contentLength ?? 0;
    var received = 0;
    final sink = file.openWrite();
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        if (total > 0) {
          progress = received / total;
          notifyListeners();
        }
      }
    } finally {
      await sink.close();
      hasher.close();
    }
    if (digestSink.value.toString() != m.sha256) {
      await file.delete();
      throw const FormatException('Файл обновления повреждён, попробуйте ещё раз');
    }
    return file.path;
  }

  /// After the user granted "install unknown apps" in settings and came back.
  Future<void> onResume() async {
    if (stage == UpdateStage.needsPermission) {
      _set(UpdateStage.available);
      await downloadAndInstall();
    } else {
      await check();
    }
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
