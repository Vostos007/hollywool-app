## What and why

<!-- One concern per PR. Link the thread, issue or ADR. -->

## How it was verified

<!-- Evidence, not confidence: commands run and their result, screenshots of the app, k6 numbers. -->

- [ ] `dart format`, `flutter analyze`, `flutter test` (mobile changed)
- [ ] `go test -race ./...`, `golangci-lint run` (bff changed)
- [ ] `vendor/bin/phpunit`, `vendor/bin/phpstan analyse` (bitrix-module changed)
- [ ] Checked in the test build on a device or emulator (UI changed): screenshot below

## Definition of done

- [ ] New behaviour has tests; a fixed bug has a test that failed before the fix
- [ ] API change: contract (`contracts/`) updated in the same PR, old app versions keep working
- [ ] Risky feature is behind a remote flag in `GET /v1/config` so it can be switched off without a build
- [ ] No secrets, server addresses or customer data (see AGENTS.md)
- [ ] "What's new" line for the owner (Russian, plain words) below

## Что нового (для владельца)

<!-- 1–2 строки: что увидит покупатель или Ilia в тестовой сборке и что проверить. -->
