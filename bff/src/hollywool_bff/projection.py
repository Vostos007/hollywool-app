"""Builds read-model rows (product card, tile, search text) from a catalog document.

Input is the catalog fixture format produced by tools/fixtures/generate_catalog.py, which is also
the shape the Bitrix module export will use: {"product": <contract Product>, "meta": {...}}.
"""

from __future__ import annotations

import hashlib
from dataclasses import dataclass
from datetime import datetime
from typing import Any

import orjson

from .search_text import normalize

STOCK_ORDER = {"in_stock": 0, "low": 1, "preorder": 2, "out_of_stock": 3}
TILE_SWATCHES = 6


def _available(v: dict[str, Any]) -> bool:
    return bool(v["stock"]["level"] in ("in_stock", "low", "preorder"))


def sort_variants(variants: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Available first, then by color number / option value, so the palette starts with what can be bought."""

    def key(v: dict[str, Any]) -> tuple[int, str]:
        num = (v.get("swatch") or {}).get("number") or next(iter(v.get("optionValues", {}).values()), "")
        return (0 if _available(v) else 1, str(num).zfill(6))

    return sorted(variants, key=key)


@dataclass(frozen=True)
class ProductRow:
    id: str
    slug: str
    name: str
    brand: str
    section_path: list[str]
    doc: dict[str, Any]
    tile: dict[str, Any]
    facets: dict[str, list[str]]
    price_min: int
    price_per100g_min: int | None
    in_stock: bool
    popularity: int
    created_at: datetime
    search_text: str
    version: str
    variants: list[dict[str, Any]]


def build_row(item: dict[str, Any]) -> ProductRow:
    product = dict(item["product"])
    meta = item["meta"]
    variants = sort_variants(product["variants"])
    product["variants"] = variants

    prices = [v["price"]["current"]["amountMinor"] for v in variants]
    per100 = [v["price"]["per100g"]["amountMinor"] for v in variants if v["price"].get("per100g")]
    cheapest = min(variants, key=lambda v: v["price"]["current"]["amountMinor"])
    tile_price = dict(cheapest["price"])
    if len(set(prices)) > 1:
        tile_price["from"] = True
    in_stock = any(_available(v) for v in variants)

    swatches = [v["swatch"] for v in variants if v.get("swatch")][:TILE_SWATCHES]
    tile: dict[str, Any] = {
        "id": product["id"],
        "slug": product["slug"],
        "name": product["name"],
        "brand": product.get("brand", ""),
        "price": tile_price,
        "inStock": in_stock,
        "badges": meta.get("badges", []),
        "shortFacts": meta.get("shortFacts", {}),
        "swatches": swatches,
        "variantCount": len(variants),
    }
    first_image = next((img for v in variants for img in v.get("images", [])), None)
    if first_image:
        tile["imageUrl"] = first_image

    words = [product["name"], product.get("brand", "")]
    words += [p["value"] for p in product.get("properties", [])]
    search_text = normalize(" ".join(words))

    doc_bytes = orjson.dumps(product, option=orjson.OPT_SORT_KEYS)
    version = hashlib.sha256(doc_bytes).hexdigest()[:16]

    return ProductRow(
        id=product["id"],
        slug=product["slug"],
        name=product["name"],
        brand=product.get("brand", ""),
        section_path=list(meta["sectionPath"]),
        doc=product,
        tile=tile,
        facets={k: list(v) for k, v in meta.get("facets", {}).items()},
        price_min=min(prices),
        price_per100g_min=min(per100) if per100 else None,
        in_stock=in_stock,
        popularity=int(meta.get("popularity", 0)),
        created_at=datetime.fromisoformat(meta["createdAt"]),
        search_text=search_text,
        version=version,
        variants=variants,
    )
