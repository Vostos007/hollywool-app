# Agent rules (public repo)

Everything committed here is public forever. Write code as if an attacker reads it.

## Allowed
Code, tests, infrastructure templates without values, synthetic fixtures in `tools/fixtures/`, workflows in `.github/workflows/`.

## Never commit
- Secrets, keys, tokens, certificates, keystores, `.env` files.
- Server addresses, Bitrix admin URLs, customer data, DB dumps, 1C exports.
- The real catalog (synthetic data only), the Bitrix core distribution, code of the existing site.

Environment values, deploy and legacy site code live in the private repo `hollywool-app-private`.

## Before every commit
- `gitleaks protect --staged` (or `pre-commit install` once, the hook runs gitleaks).
- Never bypass GitHub push protection: remove the secret instead.
- A secret reached a commit: tell the owner at once, the key gets rotated.

## Configuration
Use `--dart-define` and variables from GitHub Environments (`staging`, `release`). No hardcoded values.

## CI rules
- Trigger on `pull_request`, never `pull_request_target`.
- Minimal `permissions`, actions pinned by full commit SHA, `concurrency` with cancel-in-progress.
- Store signing and release only on tag `v*` through the `release` Environment.
- Exception: the test channel. On `main`, the `test-channel` job signs the `direct` test APK with the test key from the `test-distribution` Environment and publishes it to the `test-channel` GitHub Release (ADR 0004). The test key never signs store builds.
- Heavy suites (iOS e2e, load) run nightly or by PR label.
- Tests run in GitHub-hosted cloud CI. Every new test suite gets a workflow job.
- e2e and load tests only against a stand started inside CI. Never against production hollywool.ru.
- **No self-hosted runners on this public repo.**

Full project rules: Google Drive folder "Hollywool App" / `~/Dev/hollywool-app/AGENTS.md` (owner machine).
