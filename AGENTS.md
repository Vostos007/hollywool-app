# Agent rules (public repo)

> **This repository is a read-only export.** Development happens in the private repository
> `Vostos007/hollywool-app-private`, directory `app/`; every merge there is published here
> automatically with history preserved (ADR 0007). Do not push or open pull requests here:
> `main` accepts only the export. Private PRs are checked here on `preview/pr-<N>` branches
> (`.github/workflows/preview.yml`).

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
- Use the private source repository for changes. Merge ordinary changes after independent review and required publication safeguards. Respect all required checks during migration. Verify the public main checks even when preview cleanup cancels a preview. Track failures by commit and retest fixes.
- Treat signed builds, mobile releases, access, money, customer data, delivery controls, CI changes and uncertain impact as strict. Require the complete successful checks for the exact revision before merging strict changes. Keep `all-checks` for direct pull requests here.
- A mistake repeated twice becomes a rule in this file.

## Configuration
Use `--dart-define` and variables from GitHub Environments (`staging`, `release`). No hardcoded values.

## CI rules
- Trigger on `pull_request` or `push` to `preview/**` (private PRs), never `pull_request_target`. `push` to `main` and nightly schedules are kept on purpose: main runs are the post-merge check and publish the test channel, nightly catches new advisories.
- Minimal `permissions`, actions pinned by full commit SHA, `actions/checkout` with `persist-credentials: false`, `concurrency` with cancel-in-progress.
- Store signing and release only on tag `v*` through the `release` Environment.
- Exception: the test channel. On `main`, the `test-channel` job of `mobile-release.yml` signs the `direct` test APK with the test key from the `test-distribution` Environment and publishes it to the `test-channel` GitHub Release (ADR 0004). The test key never signs store builds.
- Heavy suites (iOS e2e, load) run nightly or by PR label. Exception: the Android e2e of the main customer path (`mobile/integration_test`, workflow `mobile-e2e.yml`) runs on every PR that changes `mobile/`. A new customer-facing step (checkout, payment) extends that test in the same PR.
- Tests run in GitHub-hosted cloud CI. Every new test suite gets a workflow job.
- e2e and load tests only against a stand started inside CI. Never against production hollywool.ru.
- **No self-hosted runners on this public repo.**

Full project rules: Google Drive folder "Hollywool App" / `~/Dev/hollywool-app/AGENTS.md` (owner machine).
