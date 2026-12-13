"""Load a catalog fixture into the read model (full replace in one transaction).

python -m hollywool_bff.seed path/to/catalog.json
"""

from __future__ import annotations

import argparse
import asyncio
import sys
from pathlib import Path
from typing import Any

import asyncpg

from . import jsonutil
from .db import create_pool, ensure_schema
from .projection import build_row
from .settings import get_settings


async def load_catalog(pool: asyncpg.Pool[Any], catalog: dict[str, Any]) -> int:
    if catalog.get("format") != 1:
        raise ValueError(f"unsupported catalog format: {catalog.get('format')!r}")
    rows = [build_row(item) for item in catalog["products"]]
    async with pool.acquire() as conn, conn.transaction():
        await conn.execute("TRUNCATE products, variants, catalog_meta")
        await conn.executemany(
            "INSERT INTO catalog_meta (key, value) VALUES ($1, $2)",
            [("sections", catalog["sections"]), ("facets", catalog["facets"])],
        )
        # executemany, not COPY: asyncpg has no binary COPY encoder for jsonb.
        await conn.executemany(
            "INSERT INTO products (id, slug, name, brand, section_path, doc, tile, facets, price_min, "
            "price_per100g_min, in_stock, popularity, created_at, search_text, version) "
            "VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)",
            [
                (
                    r.id,
                    r.slug,
                    r.name,
                    r.brand,
                    r.section_path,
                    r.doc,
                    r.tile,
                    r.facets,
                    r.price_min,
                    r.price_per100g_min,
                    r.in_stock,
                    r.popularity,
                    r.created_at,
                    r.search_text,
                    r.version,
                )
                for r in rows
            ],
        )
        await conn.executemany(
            "INSERT INTO variants (id, product_id, position, color_number, color_label, doc) "
            "VALUES ($1, $2, $3, $4, $5, $6)",
            [
                (v["id"], r.id, pos, (v.get("swatch") or {}).get("number"), (v.get("swatch") or {}).get("label"), v)
                for r in rows
                for pos, v in enumerate(r.variants)
            ],
        )
    return len(rows)


async def _main(catalog: dict[str, Any], source: str) -> int:
    settings = get_settings()
    pool = await create_pool(settings.database_url)
    try:
        await ensure_schema(pool)
        n = await load_catalog(pool, catalog)
    finally:
        await pool.close()
    print(f"loaded {n} products from {source}", file=sys.stderr)
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Load a catalog fixture into the BFF read model")
    ap.add_argument("path", type=Path)
    args = ap.parse_args()
    return asyncio.run(_main(jsonutil.loads(args.path.read_bytes()), str(args.path)))


if __name__ == "__main__":
    raise SystemExit(main())
