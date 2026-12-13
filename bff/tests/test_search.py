"""Search: words, color number, color name, wrong keyboard layout, typos."""

from typing import Any

import httpx

from hollywool_bff.search_text import layout_swap, normalize

from .contract import validate


def test_layout_swap() -> None:
    assert layout_swap("ghz;f") == "пряжа"
    assert layout_swap("пряжа") == "ghz;f"
    assert layout_swap("12") is None
    assert normalize("Ёлка ") == "елка"


async def _search(client: httpx.AsyncClient, q: str) -> dict[str, Any]:
    r = await client.get("/v1/search", params={"q": q, "limit": 60})
    assert r.status_code == 200, r.text
    body: dict[str, Any] = r.json()
    validate("/v1/search", body)
    return body


async def test_search_by_name(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    target = products[0]
    body = await _search(client, target["name"])
    assert body["items"][0]["id"] == target["id"]
    word = target["name"].split()[-1]
    body = await _search(client, f"{target['brand']} {word}")
    assert target["id"] in [t["id"] for t in body["items"]]


async def test_search_by_color_number_with_product_word(
    client: httpx.AsyncClient, products: list[dict[str, Any]]
) -> None:
    target = next(p for p in products if len(p["variants"]) > 10)
    number = target["variants"][3]["swatch"]["number"]
    line_word = target["name"].split()[-1]
    body = await _search(client, f"{line_word} {number}")
    assert target["id"] in [t["id"] for t in body["items"]]


async def test_search_by_color_name(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    label = products[2]["variants"][0]["swatch"]["label"]  # "07 Пыльный шафрановый"
    color_word = label.split()[-1]
    body = await _search(client, color_word)
    assert products[2]["id"] in [t["id"] for t in body["items"]]


async def test_search_wrong_layout(client: httpx.AsyncClient, products: list[dict[str, Any]]) -> None:
    russian_word = next(
        w for p in products for w in p["name"].split() if w.isalpha() and w[0] in "АБВГДЕЖЗИКЛМНОПРСТУФХЦЧШЩЭЮЯ"
    )
    retyped = layout_swap(russian_word)
    assert retyped
    body = await _search(client, retyped)
    assert body["total"] > 0
    assert any(russian_word.lower() in t["name"].lower() for t in body["items"])


async def test_search_typo(client: httpx.AsyncClient) -> None:
    body = await _search(client, "Northwnd")
    assert body["total"] > 0
    assert all(t["brand"] == "Northwind Yarns" for t in body["items"][:3])


async def test_search_with_filter(client: httpx.AsyncClient) -> None:
    body = (await client.get("/v1/search", params={"q": "спицы", "filter[brand]": "alpaka-lab"})).json()
    assert all(t["brand"] == "Alpaka Lab" for t in body["items"])


async def test_search_nothing(client: httpx.AsyncClient) -> None:
    body = await _search(client, "zzzzqqqq")
    assert body["total"] == 0 and body["items"] == []


async def test_suggest(client: httpx.AsyncClient) -> None:
    r = await client.get("/v1/search/suggest", params={"q": "north"})
    assert r.status_code == 200
    validate("/v1/search/suggest", r.json())
    kinds = {s["kind"] for s in r.json()["items"]}
    assert "brand" in kinds


async def test_search_rejects_empty(client: httpx.AsyncClient) -> None:
    assert (await client.get("/v1/search", params={"q": ""})).status_code == 400
