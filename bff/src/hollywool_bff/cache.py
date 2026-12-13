"""Valkey cache for ready JSON responses. Fails open: if Valkey is down, requests go to PostgreSQL."""

from __future__ import annotations

import logging
from collections.abc import Awaitable, Callable
from typing import Any

from valkey.asyncio import Valkey

log = logging.getLogger(__name__)

PREFIX = "hw:bff:v1:"


class Cache:
    def __init__(self, client: Valkey | None) -> None:
        self._client = client

    @classmethod
    def from_url(cls, url: str) -> Cache:
        return cls(Valkey.from_url(url, socket_timeout=0.2, socket_connect_timeout=0.2))

    async def get_or_set(self, key: str, ttl: int, produce: Callable[[], Awaitable[bytes | None]]) -> bytes | None:
        full_key = PREFIX + key
        if self._client is not None:
            try:
                cached: Any = await self._client.get(full_key)
                if cached is not None:
                    return bytes(cached)
            except Exception as exc:
                log.warning("cache get failed: %s", exc)
        value = await produce()
        if value is not None and self._client is not None:
            try:
                await self._client.set(full_key, value, ex=ttl)
            except Exception as exc:
                log.warning("cache set failed: %s", exc)
        return value

    async def invalidate_all(self) -> None:
        if self._client is None:
            return
        try:
            async for key in self._client.scan_iter(match=PREFIX + "*", count=500):
                await self._client.delete(key)
        except Exception as exc:
            log.warning("cache invalidate failed: %s", exc)

    async def ping(self) -> bool:
        if self._client is None:
            return False
        try:
            return bool(await self._client.ping())
        except Exception:
            return False

    async def close(self) -> None:
        if self._client is not None:
            await self._client.aclose()
