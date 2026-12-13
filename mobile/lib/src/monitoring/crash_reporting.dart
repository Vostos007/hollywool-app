import 'dart:async';

import 'package:appmetrica_plugin/appmetrica_plugin.dart';
import 'package:flutter/foundation.dart';

import '../config.dart';

/// Crash and error reporting to AppMetrica (ADR 0006): data stays in Russia, works without Google services.
///
/// Off when the build has no APPMETRICA_API_KEY (tests, local runs, PR builds).
/// Privacy (152-FZ): no user id, e-mail, phone or name is ever sent; location and advertising
/// identifiers are off. Only the app version, build, store, device model and the stack trace go out.
class CrashReporting {
  CrashReporting._();

  static bool _active = false;

  /// True after [start] activated AppMetrica.
  static bool get active => _active;

  /// Call once from main() after WidgetsFlutterBinding.ensureInitialized().
  static Future<void> start({String apiKey = AppConfig.appMetricaApiKey}) async {
    if (apiKey.isEmpty || _active || kIsWeb) return;
    try {
      await AppMetrica.activate(
        AppMetricaConfig(
          apiKey,
          appVersion: AppConfig.versionName,
          appBuildNumber: AppConfig.buildNumber,
          appEnvironment: {'store': AppConfig.store},
          errorEnvironment: {'store': AppConfig.store},
          crashReporting: true, // native crashes
          flutterCrashReporting: true, // FlutterError.onError
          nativeCrashReporting: true,
          locationTracking: false,
          advIdentifiersTracking: false,
          logs: kDebugMode,
        ),
      );
      _active = true;
      // Errors outside the Flutter framework (async gaps, isolates' platform callbacks).
      final previous = PlatformDispatcher.instance.onError;
      PlatformDispatcher.instance.onError = (error, stack) {
        unawaited(reportError(error, stack, fatal: true));
        return previous?.call(error, stack) ?? true;
      };
    } catch (_) {
      // Monitoring must never stop the app from starting.
    }
  }

  /// For caught errors that still matter (a failed order, a broken server answer).
  /// [message] must not contain personal data.
  static Future<void> reportError(Object error, StackTrace? stack, {String? message, bool fatal = false}) async {
    if (!_active) return;
    final description = AppMetricaErrorDescription(
      stack ?? StackTrace.current,
      message: message ?? error.toString(),
      type: error.runtimeType.toString(),
    );
    try {
      if (fatal) {
        await AppMetrica.reportUnhandledException(description);
      } else {
        await AppMetrica.reportError(message: message ?? error.runtimeType.toString(), errorDescription: description);
      }
    } catch (_) {}
  }
}
