"""The cache fails open: a dead Valkey never breaks catalog reads."""

from hollywool_bff.cache import Cache


async def test_cache_fails_open_when_valkey_is_down() -> None:
    cache = Cache.from_url("valkey://127.0.0.1:1/0")
    calls = 0

    async def produce() -> bytes:
        nonlocal calls
        calls += 1
        return b"{}"

    assert await cache.get_or_set("k", 10, produce) == b"{}"
    assert await cache.get_or_set("k", 10, produce) == b"{}"
    assert calls == 2
    assert await cache.ping() is False
    await cache.close()


async def test_cache_hit(settings) -> None:  # type: ignore[no-untyped-def]
    cache = Cache.from_url(settings.valkey_url)
    await cache.invalidate_all()
    calls = 0

    async def produce() -> bytes:
        nonlocal calls
        calls += 1
        return b"[1]"

    assert await cache.get_or_set("hit-test", 10, produce) == b"[1]"
    assert await cache.get_or_set("hit-test", 10, produce) == b"[1]"
    assert calls == 1
    await cache.close()
