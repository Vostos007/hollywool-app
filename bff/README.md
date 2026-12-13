# hollywool-bff

Backend-for-frontend of the mobile app: Python 3.13, FastAPI, PostgreSQL (read model), Valkey (cache).
Implements the catalog part of [`contracts/mobile-api/openapi.yaml`](../contracts/mobile-api/openapi.yaml):
config, home, sections, product lists with facets, product card with all colors, variant batch, search and suggestions.

Catalog reads never call the shop engine. The read model is filled by the sync worker (next step, from the Bitrix
module) or, for tests and the demo stand, by the seed loader from the synthetic catalog.

## Run locally

```bash
docker compose -f infra/compose/docker-compose.yml up -d --build   # postgres, valkey, bff on :8080
docker compose -f infra/compose/docker-compose.yml run --rm seed   # load the synthetic catalog
open http://localhost:8080/docs
```

## Tests

CI runs them on every PR (`.github/workflows/bff.yml`) against real PostgreSQL and Valkey service containers.
Contract tests validate every response against the OpenAPI file. Nightly runs use the full-size catalog.

```bash
uv sync && uv run pytest        # needs HW_DATABASE_URL / HW_VALKEY_URL pointing at a throwaway stand
uv run ruff check . && uv run mypy
```

## Search

`repository.search_ids` is a PostgreSQL fallback (words, color number and name, wrong keyboard layout, trigram typos).
Production search moves to the shop's OpenSearch (ADR 0003); the API shape stays the same.

## Settings

Environment variables with prefix `HW_` (see `settings.py`). Real values live in the private repo.
