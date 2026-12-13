# hollywool-bff

Backend-for-frontend of the mobile app: Go (standard `net/http`), PostgreSQL read model via pgx, Valkey cache.
Implements the catalog part of [`contracts/mobile-api/openapi.yaml`](../contracts/mobile-api/openapi.yaml):
config, home, sections, product lists with facets, product card with all colors, variant batch, search and suggestions.
Why Go: ADR 0005 in the project docs (`docs/decisions/0005-bff-in-go.md`).

Catalog reads never call the shop engine. The read model is filled by the sync worker (next step, from the Bitrix
module) or, for tests and the demo stand, by `bff seed` from the synthetic catalog.

## Layout

```
cmd/bff                 entry point: serve | seed <file.json> | healthcheck
internal/api            HTTP handlers, query validation, problem+json, ETag, gzip
internal/catalog        read model: projection (card, tile, search text), seed loader, SQL queries, search
internal/cache          Valkey cache, fails open (a dead cache never breaks reads)
internal/db             pgx pool and idempotent schema (schema.sql)
internal/config         HW_* environment variables
internal/contracttest   validates JSON against the OpenAPI file (tests only)
```

## Run locally

```bash
docker compose -f infra/compose/docker-compose.yml up -d --build    # postgres, valkey, bff on :8080
docker compose -f infra/compose/docker-compose.yml run --rm seed    # generate and load the synthetic catalog
curl -s 'http://localhost:8080/v1/search?q=northwind' | head -c 300
```

## Tests and checks

CI runs them on every PR (`.github/workflows/bff.yml`) against real PostgreSQL and Valkey service containers:
`golangci-lint`, `go test -race` (every response is validated against the OpenAPI file), the Docker stand and a k6
load test (`load/k6/catalog.js`, goal p95 < 150 ms). `govulncheck` runs in `security.yml` and is a required check.
Nightly runs use the full-size catalog.

```bash
go test ./...          # needs HW_DATABASE_URL / HW_VALKEY_URL pointing at a throwaway stand
golangci-lint run      # v2, config in .golangci.yml
```

## Search

`Repository.SearchIDs` is a PostgreSQL fallback (words, color number and name, wrong keyboard layout, trigram typos).
Production search moves to the shop's OpenSearch (ADR 0003); the API shape stays the same.

## Settings

Environment variables with prefix `HW_` (see `internal/config`). Real values live in the private repo.

Feature flags (kill switches) for `GET /v1/config`: `HW_FEATURES="checkout=on,dyeLot=off"` (see `internal/features`). A risky feature ships with its flag off and is switched on or off by changing this variable and restarting the BFF, without an app build. `HW_MIN_SUPPORTED_VERSION` makes older apps show the "please update" screen.
