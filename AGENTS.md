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

## Pull requests
- One concern per PR, small diffs. Split big work into a chain of PRs, each green on its own.
- Fill in `.github/pull_request_template.md`: how it was verified (commands and results), definition of done, a plain Russian "what's new" line for the owner.
- CI is the merge gate: PRs to `main` are merged by agents once all required checks are green and review comments are resolved. The required check `all-checks` (workflow `ci-gate.yml`) waits for every other check on the PR and fails if any failed, so path-filtered workflows are covered.
- A mistake repeated twice becomes a rule in this file.

## Configuration
Use `--dart-define` and variables from GitHub Environments (`staging`, `release`). No hardcoded values.

## CI rules
- Trigger on `pull_request`, never `pull_request_target`.
- Minimal `permissions`, actions pinned by full commit SHA, `concurrency` with cancel-in-progress.
- Store signing and release only on tag `v*` through the `release` Environment.
- Exception: the test channel. On `main`, the `test-channel` job of `mobile-release.yml` signs the `direct` test APK with the test key from the `test-distribution` Environment and publishes it to the `test-channel` GitHub Release (ADR 0004). The test key never signs store builds.
- Heavy suites (iOS e2e, load) run nightly or by PR label. Exception: the Android e2e of the main customer path (`mobile/integration_test`, workflow `mobile-e2e.yml`) runs on every PR that changes `mobile/`. A new customer-facing step (checkout, payment) extends that test in the same PR.
- Tests run in GitHub-hosted cloud CI. Every new test suite gets a workflow job.
- e2e and load tests only against a stand started inside CI. Never against production hollywool.ru.
- **No self-hosted runners on this public repo.**

Full project rules: Google Drive folder "Hollywool App" / `~/Dev/hollywool-app/AGENTS.md` (owner machine).
