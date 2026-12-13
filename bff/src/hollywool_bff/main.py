"""FastAPI application: mobile API v1 (catalog part) over the read model."""

from __future__ import annotations

import logging
import re
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Annotated, Any
from urllib.parse import urlencode

from fastapi import FastAPI, HTTPException, Path, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from starlette.exceptions import HTTPException as StarletteHTTPException

from . import __version__, jsonutil
from .cache import Cache
from .db import create_pool, ensure_schema
from .repository import BadRequestError, CatalogRepository, decode_cursor, parse_filters
from .repository import Query as CatalogQuery
from .settings import Settings, get_settings

log = logging.getLogger("hollywool_bff")

FILTER_PARAM_RE = re.compile(r"^filter\[([^\]]{1,32})\]$")
Sort = Annotated[str, Query(pattern="^(popular|new|price_asc|price_desc|price_per_100g_asc|name)$")]
Limit = Annotated[int, Query(ge=1, le=60)]


def json_response(body: bytes, status: int = 200, headers: dict[str, str] | None = None) -> Response:
    return Response(content=body, status_code=status, media_type="application/json", headers=headers)


def problem(status: int, title: str, detail: str | None = None, code: str | None = None) -> Response:
    body: dict[str, Any] = {"type": "about:blank", "title": title, "status": status}
    if detail:
        body["detail"] = detail
    if code:
        body["code"] = code
    return Response(content=jsonutil.dumps(body), status_code=status, media_type="application/problem+json")


def _filters_from(request: Request) -> dict[str, str]:
    raw: dict[str, str] = {}
    for key, value in request.query_params.multi_items():
        m = FILTER_PARAM_RE.match(key)
        if m:
            raw[m.group(1)] = ",".join(filter(None, [raw.get(m.group(1)), value]))
    return raw


def _cache_key(prefix: str, request: Request) -> str:
    return prefix + ":" + urlencode(sorted(request.query_params.multi_items()))


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        pool = await create_pool(settings.database_url, settings.db_pool_min, settings.db_pool_max)
        await ensure_schema(pool)
        app.state.pool = pool
        app.state.repo = CatalogRepository(pool)
        app.state.cache = Cache.from_url(settings.valkey_url)
        try:
            yield
        finally:
            await app.state.cache.close()
            await pool.close()

    app = FastAPI(
        title="Hollywool Mobile API (BFF)",
        version=__version__,
        lifespan=lifespan,
        docs_url="/docs",
        redoc_url=None,
        openapi_url="/openapi-generated.json",
    )

    @app.exception_handler(StarletteHTTPException)
    async def http_error(_: Request, exc: StarletteHTTPException) -> Response:
        return problem(exc.status_code, str(exc.detail))

    @app.exception_handler(RequestValidationError)
    async def validation_error(_: Request, exc: RequestValidationError) -> Response:
        first = exc.errors()[0] if exc.errors() else {}
        where = ".".join(str(p) for p in first.get("loc", []))
        return problem(400, "Bad request", f"{where}: {first.get('msg', 'invalid')}", "request.invalid")

    @app.exception_handler(BadRequestError)
    async def bad_request(_: Request, exc: BadRequestError) -> Response:
        return problem(400, "Bad request", str(exc), "request.invalid")

    def repo(request: Request) -> CatalogRepository:
        r: CatalogRepository = request.app.state.repo
        return r

    def cache(request: Request) -> Cache:
        c: Cache = request.app.state.cache
        return c

    # ------------------------------------------------------------- service

    @app.get("/healthz", include_in_schema=False)
    async def healthz(request: Request) -> Response:
        async with request.app.state.pool.acquire() as conn:
            await conn.fetchval("SELECT 1")
        return json_response(jsonutil.dumps({"status": "ok", "cache": await cache(request).ping()}))

    # -------------------------------------------------------------- config

    @app.get("/v1/config")
    async def get_config(
        platform: Annotated[str, Query(pattern="^(ios|android)$")],
        app_version: Annotated[str, Query(alias="appVersion", pattern=r"^\d+\.\d+\.\d+$")],
    ) -> Response:
        body = {
            "minSupportedVersion": settings.min_supported_version,
            "latestVersion": settings.latest_version,
            "features": {"stockAlerts": False, "dyeLot": False, "knitAlongs": False, "checkout": False},
        }
        return json_response(jsonutil.dumps(body))

    # ------------------------------------------------------------- catalog

    @app.get("/v1/home")
    async def get_home(request: Request) -> Response:
        async def produce() -> bytes:
            return jsonutil.dumps(await repo(request).home())

        body = await cache(request).get_or_set("home", settings.cache_ttl_list, produce)
        assert body is not None  # noqa: S101
        return json_response(body)

    @app.get("/v1/catalog/sections")
    async def list_sections(request: Request) -> Response:
        async def produce() -> bytes:
            return jsonutil.dumps({"items": await repo(request).sections()})

        body = await cache(request).get_or_set("sections", settings.cache_ttl_list, produce)
        assert body is not None  # noqa: S101
        return json_response(body)

    @app.get("/v1/catalog/products")
    async def list_products(
        request: Request,
        section: Annotated[str | None, Query(max_length=100)] = None,
        in_stock: Annotated[bool, Query(alias="inStock")] = False,
        sort: Sort = "popular",
        cursor: Annotated[str | None, Query(max_length=64)] = None,
        limit: Limit = 24,
    ) -> Response:
        q = CatalogQuery(
            section=section,
            filters=parse_filters(_filters_from(request)),
            in_stock=in_stock,
            sort=sort,
            offset=decode_cursor(cursor),
            limit=limit,
        )

        async def produce() -> bytes:
            return jsonutil.dumps(await repo(request).list_products(q))

        body = await cache(request).get_or_set(_cache_key("list", request), settings.cache_ttl_list, produce)
        assert body is not None  # noqa: S101
        return json_response(body)

    @app.get("/v1/catalog/products/{productId}")
    async def get_product(
        request: Request, product_id: Annotated[str, Path(alias="productId", max_length=200)]
    ) -> Response:
        async def produce() -> bytes | None:
            found = await repo(request).product(product_id)
            if found is None:
                return None
            doc, version = found
            return version.encode() + b"\n" + jsonutil.dumps(doc)

        cached = await cache(request).get_or_set("product:" + product_id, settings.cache_ttl_product, produce)
        if cached is None:
            raise HTTPException(status_code=404, detail="Product not found")
        version, body = cached.split(b"\n", 1)
        etag = f'"{version.decode()}"'
        if request.headers.get("if-none-match") == etag:
            return Response(status_code=304, headers={"ETag": etag})
        return json_response(body, headers={"ETag": etag, "Cache-Control": "public, max-age=30"})

    @app.get("/v1/catalog/variants")
    async def get_variants(request: Request, ids: Annotated[str, Query(min_length=1, max_length=8000)]) -> Response:
        id_list = [i for i in ids.split(",") if i][:200]
        return json_response(jsonutil.dumps({"items": await repo(request).variants(id_list)}))

    # -------------------------------------------------------------- search

    @app.get("/v1/search")
    async def search(
        request: Request,
        q: Annotated[str, Query(min_length=1, max_length=200)],
        sort: Sort = "popular",
        cursor: Annotated[str | None, Query(max_length=64)] = None,
        limit: Limit = 24,
    ) -> Response:
        filters = parse_filters(_filters_from(request))
        offset = decode_cursor(cursor)

        async def produce() -> bytes:
            ids = await repo(request).search_ids(q)
            query = CatalogQuery(filters=filters, sort=sort, offset=offset, limit=limit, search_ids=ids)
            return jsonutil.dumps(await repo(request).list_products(query))

        body = await cache(request).get_or_set(_cache_key("search", request), settings.cache_ttl_list, produce)
        assert body is not None  # noqa: S101
        return json_response(body)

    @app.get("/v1/search/suggest")
    async def suggest(request: Request, q: Annotated[str, Query(min_length=1, max_length=100)]) -> Response:
        return json_response(jsonutil.dumps({"items": await repo(request).suggest(q)}))

    return app


app = create_app()
