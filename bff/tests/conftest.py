"""Test stand: real PostgreSQL and Valkey (CI service containers or local), synthetic catalog."""

import importlib.util
import os
from collections.abc import AsyncIterator
from pathlib import Path
from typing import Any

import httpx
import pytest

from hollywool_bff.main import create_app
from hollywool_bff.seed import load_catalog
from hollywool_bff.settings import Settings

REPO_ROOT = Path(__file__).resolve().parents[2]
GENERATOR = REPO_ROOT / "tools" / "fixtures" / "generate_catalog.py"


def _load_generator() -> Any:
    spec = importlib.util.spec_from_file_location("generate_catalog", GENERATOR)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture(scope="session")
def catalog() -> dict[str, Any]:
    size = os.environ.get("HW_TEST_CATALOG_SIZE", "demo")
    return _load_generator().generate(size)


@pytest.fixture(scope="session")
def settings() -> Settings:
    return Settings()


@pytest.fixture(scope="session")
async def app(settings: Settings, catalog: dict[str, Any]) -> AsyncIterator[Any]:
    application = create_app(settings)
    async with application.router.lifespan_context(application):
        await load_catalog(application.state.pool, catalog)
        await application.state.cache.invalidate_all()
        yield application


@pytest.fixture(scope="session")
async def client(app: Any) -> AsyncIterator[httpx.AsyncClient]:
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


@pytest.fixture(scope="session")
def products(catalog: dict[str, Any]) -> list[dict[str, Any]]:
    return [item["product"] for item in catalog["products"]]
