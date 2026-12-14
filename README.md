# Hollywool App

Mobile app for hollywool.ru: Flutter client, backend-for-frontend, API contracts and tests.

This repository is published automatically from a private monorepo (ADR 0007); pull requests
are not accepted here. Test builds: [test-channel release](../../releases/tag/test-channel).

## Layout

| Folder | Purpose |
|---|---|
| `mobile/` | Flutter client |
| `bff/` | Backend-for-frontend |
| `contracts/` | API contracts |
| `bitrix-module/` | New Bitrix mobile API module (only) |
| `sync/` | Data sync |
| `e2e/` | End-to-end tests |
| `load/` | Load tests |
| `infra/` | Infrastructure templates, no values |
| `tools/fixtures/` | Synthetic test data |

Install the test build: download `hollywool-test.apk` from the [test-channel release](../../releases/tag/test-channel) once; after that the app updates itself.

Rules for contributors and agents: [AGENTS.md](AGENTS.md).

## License

No license. All rights reserved.
