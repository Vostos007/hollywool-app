// Build-time configuration. Values come from --dart-define; nothing here is secret.

class AppConfig {
  /// Base URL of the BFF. Empty = demo mode on the bundled synthetic catalog (no server needed).
  static const apiBaseUrl = String.fromEnvironment('API_BASE_URL');

  /// URL of the update manifest for the direct (sideload) channel. Empty = updater off.
  static const updateManifestUrl = String.fromEnvironment('UPDATE_MANIFEST_URL');

  /// Monotonic build number set by CI (= Android versionCode).
  static const buildNumber = int.fromEnvironment('APP_BUILD', defaultValue: 0);

  static const versionName = String.fromEnvironment('APP_VERSION', defaultValue: '0.1.0');

  /// Distribution channel: direct (test APK), play, rustore, appstore.
  static const store = String.fromEnvironment('STORE', defaultValue: 'direct');

  /// AppMetrica API key (crash reporting, ADR 0006). Not a secret: it ships inside the app.
  /// Empty = monitoring off (tests, local runs, PR builds).
  static const appMetricaApiKey = String.fromEnvironment('APPMETRICA_API_KEY');

  static bool get demoMode => apiBaseUrl.isEmpty;
}
