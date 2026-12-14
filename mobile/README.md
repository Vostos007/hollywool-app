# Hollywool mobile app (Flutter)

iOS and Android client. First screens: catalog with sections, filters and sort; search by name, brand and color number;
product card with the full palette (available colors first, search by number or name, collapse after 12),
price per skein, per 100 g and per 100 m, stock per color.

## Builds and flavors

| Flavor | App id | Installed from | Updates |
|---|---|---|---|
| `direct` | `ru.hollywool.app.test` ("Hollywool β") | test APK from the `test-channel` release | updates itself, one tap (ADR 0004) |
| `play` | `ru.hollywool.app` | Google Play | Google Play |
| `rustore` | `ru.hollywool.app` | RuStore | RuStore |
| iOS | `ru.hollywool.app` | TestFlight / App Store | TestFlight / App Store |

Only the `direct` flavor has the install-packages permission and the FileProvider (`android/app/src/direct/`).

## Configuration (`--dart-define`, no secrets)

| Name | Meaning |
|---|---|
| `API_BASE_URL` | BFF address. Empty = demo mode on the bundled synthetic catalog, no server needed |
| `UPDATE_MANIFEST_URL` | test channel manifest; empty = updater off |
| `APP_BUILD` | build number, set by CI (= Android versionCode) |
| `STORE` | `direct`, `play`, `rustore`, `appstore` |

## Run and test

```bash
flutter pub get
flutter run --flavor direct                      # demo mode
flutter run --flavor direct --dart-define=API_BASE_URL=http://10.0.2.2:8080
flutter test && flutter analyze
```

CI (`.github/workflows/mobile.yml`): format, analyze, tests; Android APK and iOS simulator build on every PR.
`.github/workflows/mobile-release.yml`: the same checks, then the signed test APK to the `test-channel` release on every merge to `main`. Store bundles and an iOS release build run nightly.
