# contracts

API contracts between the mobile app and the backend-for-frontend (BFF).

| File | What |
|---|---|
| `mobile-api/openapi.yaml` | Mobile API v1, draft. The app talks only to this API. |

Rules:
- Contract first: change the OpenAPI file in the same PR as the code that implements it.
- CI lints every contract with Spectral (`.spectral.yaml`). Breaking-change checks (oasdiff) are added once v1 is released.
- No real hosts, tokens or catalog data here: examples use synthetic values only.

Architecture and product decisions behind the contract are kept in the private project documents (ADR 0003).
