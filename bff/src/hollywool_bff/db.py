"""PostgreSQL pool and schema bootstrap."""

from __future__ import annotations

from importlib import resources
from typing import Any

import asyncpg
import orjson


async def _init_connection(conn: asyncpg.Connection[Any]) -> None:
    await conn.set_type_codec(
        "jsonb", encoder=lambda v: orjson.dumps(v).decode(), decoder=orjson.loads, schema="pg_catalog"
    )


async def create_pool(dsn: str, min_size: int = 1, max_size: int = 10) -> asyncpg.Pool[Any]:
    pool = await asyncpg.create_pool(dsn, min_size=min_size, max_size=max_size, init=_init_connection)
    assert pool is not None  # noqa: S101 - asyncpg types it as optional
    return pool


async def ensure_schema(pool: asyncpg.Pool[Any]) -> None:
    sql = resources.files("hollywool_bff").joinpath("schema.sql").read_text(encoding="utf-8")
    async with pool.acquire() as conn:
        # Serialize concurrent starts (api + worker) on schema creation.
        await conn.execute("SELECT pg_advisory_lock(727001)")
        try:
            await conn.execute(sql)
        finally:
            await conn.execute("SELECT pg_advisory_unlock(727001)")
