"""Catalog endpoints: behavior and contract conformance."""

from typing import Any

import httpx

from .contract import validate


async def test_config(client: httpx.AsyncClient) -> None:
    r = await client.get("/v1/config", params={"platform": "android", "appVersion": "0.1.0"})
    assert r.status_code == 200
    validate("/v1/config", r.json())


async def test_config_rejects_bad_platform(client: httpx.AsyncClient) -> None:
    r = await client.get("/v1/config", params={"platform": "windows", "appVersion": "0.1.0"})
    assert r.status_code == 400
    assert r.headers["content-type"].startswith("application/problem+json")
    validate("/v1/config", r.json(), status="default")


async def test_home(client: httpx.AsyncClient) -> None:
    r = await client.get("/v1/home")
    assert r.status_code == 200
    body = r.json()
    validate("/v1/home", body)
    kinds = [b["kind"] for b in body["blocks"]]
    assert "section_grid" in kinds and "product_rail" in kinds


async def test_sections(client: httpx.AsyncClient) -> None:
    r = await client.get("/v1/catalog/sections")
    assert r.status_code == 200
    validate("/v1/catalog/sections", r.json())
    slugs = [s["slug"] for s in r.json()["items"]]
    assert slugs == ["pryazha", "instrumenty", "aksessuary"]


async def test_list_first_page(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    r = await client.get("/v1/catalog/products", params={"limit": 10})
    assert r.status_code == 200
    body = r.json()
    validate("/v1/catalog/products", body)
    assert len(body["items"]) == 10
    assert body["total"] == len(products)
    assert body["nextCursor"]
    codes = {f["code"] for f in body["facets"]}
    assert {"brand", "colorFamily", "thickness"} <= codes


async def test_pagination_walks_all_products(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    seen: list[str] = []
    cursor = None
    for _ in range(100):
        params: dict[str, Any] = {"limit": 60, "sort": "name"}
        if cursor:
            params["cursor"] = cursor
        body = (await client.get("/v1/catalog/products", params=params)).json()
        seen += [t["id"] for t in body["items"]]
        cursor = body["nextCursor"]
        if not cursor:
            break
    assert sorted(seen) == sorted(p["id"] for p in products)


async def test_section_filter(client: httpx.AsyncClient) -> None:
    body = (await client.get("/v1/catalog/products", params={"section": "pryazha", "limit": 60})).json()
    assert body["total"] > 0
    assert all(t["swatches"] for t in body["items"]), "every yarn tile shows color swatches"
    tools = (await client.get("/v1/catalog/products", params={"section": "spitsy"})).json()
    assert tools["total"] > 0
    assert not set(t["id"] for t in tools["items"]) & set(t["id"] for t in body["items"])


async def test_facet_filter_and_counts(client: httpx.AsyncClient, catalog: dict[str, Any]) -> None:
    brand = catalog["products"][0]["meta"]["facets"]["brand"][0]
    expected = sum(1 for it in catalog["products"] if brand in it["meta"]["facets"].get("brand", []))
    body = (await client.get("/v1/catalog/products", params={"filter[brand]": brand, "limit": 60})).json()
    validate("/v1/catalog/products", body)
    assert body["total"] == expected
    brand_facet = next(f for f in body["facets"] if f["code"] == "brand")
    # The facet ignores its own filter: other brands stay visible for multi-select.
    assert len(brand_facet["values"]) > 1
    assert next(v for v in brand_facet["values"] if v["value"] == brand)["count"] == expected


async def test_in_stock_filter(client: httpx.AsyncClient) -> None:
    body = (await client.get("/v1/catalog/products", params={"inStock": "true", "limit": 60})).json()
    assert all(t["inStock"] for t in body["items"])


async def test_sort_price_per_100g(client: httpx.AsyncClient) -> None:
    body = (
        await client.get(
            "/v1/catalog/products", params={"section": "pryazha", "sort": "price_per_100g_asc", "limit": 60}
        )
    ).json()
    per100 = [t["price"]["per100g"]["amountMinor"] for t in body["items"]]
    assert per100 == sorted(per100)


async def test_bad_cursor_and_sort(client: httpx.AsyncClient) -> None:
    assert (await client.get("/v1/catalog/products", params={"cursor": "garbage!"})).status_code == 400
    assert (await client.get("/v1/catalog/products", params={"sort": "random"})).status_code == 400
    assert (await client.get("/v1/catalog/products", params={"filter[bad code]": "x"})).status_code == 400


async def test_product_card(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    big = max(products, key=lambda p: len(p["variants"]))
    r = await client.get(f"/v1/catalog/products/{big['id']}")
    assert r.status_code == 200
    body = r.json()
    validate("/v1/catalog/products/{productId}", body)
    assert len(body["variants"]) == len(big["variants"])
    levels = [v["stock"]["level"] for v in body["variants"]]
    # Available colors come first in the palette.
    first_out = levels.index("out_of_stock") if "out_of_stock" in levels else len(levels)
    assert all(lv == "out_of_stock" for lv in levels[first_out:])
    # Price per 100 g is present for yarn.
    assert all("per100g" in v["price"] for v in body["variants"])
    # ETag round trip.
    etag = r.headers["etag"]
    r2 = await client.get(f"/v1/catalog/products/{big['id']}", headers={"If-None-Match": etag})
    assert r2.status_code == 304


async def test_product_by_slug_and_404(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    r = await client.get(f"/v1/catalog/products/{products[0]['slug']}")
    assert r.status_code == 200 and r.json()["id"] == products[0]["id"]
    r = await client.get("/v1/catalog/products/p-nope")
    assert r.status_code == 404
    validate("/v1/catalog/products/{productId}", r.json(), status="404")


async def test_variants_batch(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    ids = [products[0]["variants"][0]["id"], "v-missing", products[1]["variants"][0]["id"]]
    r = await client.get("/v1/catalog/variants", params={"ids": ",".join(ids)})
    assert r.status_code == 200
    validate("/v1/catalog/variants", r.json())
    assert [v["id"] for v in r.json()["items"]] == [ids[0], ids[2]]
