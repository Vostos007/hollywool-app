"""Catalog queries over the PostgreSQL read model. Never calls the shop engine."""

from __future__ import annotations

import base64
import binascii
import re
from dataclasses import dataclass, field
from typing import Any

import asyncpg
from asyncpg.pool import PoolConnectionProxy

from .search_text import layout_swap, normalize, tokens

SORTS: dict[str, str] = {
    "popular": "p.popularity DESC, p.id",
    "new": "p.created_at DESC, p.id",
    "price_asc": "p.price_min ASC, p.id",
    "price_desc": "p.price_min DESC, p.id",
    "price_per_100g_asc": "p.price_per100g_min ASC NULLS LAST, p.price_min ASC, p.id",
    "name": "p.name ASC, p.id",
}

FACET_CODE_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{0,31}$")
MAX_FILTER_VALUES = 50


class BadRequestError(ValueError):
    pass


def encode_cursor(offset: int) -> str:
    return base64.urlsafe_b64encode(f"o:{offset}".encode()).decode().rstrip("=")


def decode_cursor(cursor: str | None) -> int:
    if not cursor:
        return 0
    try:
        raw = base64.urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)).decode()
        if not raw.startswith("o:"):
            raise ValueError(raw)
        offset = int(raw[2:])
    except (ValueError, binascii.Error, UnicodeDecodeError) as exc:
        raise BadRequestError("invalid cursor") from exc
    if offset < 0 or offset > 100_000:
        raise BadRequestError("invalid cursor")
    return offset


def parse_filters(raw: dict[str, str]) -> dict[str, list[str]]:
    """`filter[brand]=a,b` -> {"brand": ["a", "b"]}."""
    out: dict[str, list[str]] = {}
    for code, value in raw.items():
        if not FACET_CODE_RE.match(code):
            raise BadRequestError(f"invalid filter name: {code}")
        values = [v.strip() for v in value.split(",") if v.strip()]
        if len(values) > MAX_FILTER_VALUES:
            raise BadRequestError(f"too many values for filter {code}")
        if values:
            out[code] = values
    return out


@dataclass
class Query:
    section: str | None = None
    filters: dict[str, list[str]] = field(default_factory=dict)
    in_stock: bool = False
    sort: str = "popular"
    offset: int = 0
    limit: int = 24
    # Search: product ids matched by text and by color number/name, with rank.
    search_ids: list[str] | None = None


class _Where:
    def __init__(self) -> None:
        self.parts: list[str] = []
        self.args: list[Any] = []

    def add(self, sql: str, *args: Any) -> None:
        # Placeholders in `sql` are written as {} and numbered here.
        nums = []
        for a in args:
            self.args.append(a)
            nums.append(f"${len(self.args)}")
        self.parts.append(sql.format(*nums))

    def sql(self) -> str:
        return " AND ".join(self.parts) if self.parts else "TRUE"


def _base_where(q: Query, skip_facet: str | None = None) -> _Where:
    w = _Where()
    if q.section:
        w.add("p.section_path @> ARRAY[{}]::text[]", q.section)
    if q.in_stock:
        w.add("p.in_stock")
    if q.search_ids is not None:
        w.add("p.id = ANY({}::text[])", q.search_ids)
    for code, values in q.filters.items():
        if code == skip_facet:
            continue
        w.add("(p.facets -> {}) ?| {}::text[]", code, values)
    return w


class CatalogRepository:
    def __init__(self, pool: asyncpg.Pool[Any]) -> None:
        self.pool = pool

    async def meta(self, key: str) -> Any:
        async with self.pool.acquire() as conn:
            return await conn.fetchval("SELECT value FROM catalog_meta WHERE key = $1", key)

    async def sections(self) -> list[dict[str, Any]]:
        value = await self.meta("sections")
        return list(value or [])

    async def product(self, product_id: str) -> tuple[dict[str, Any], str] | None:
        async with self.pool.acquire() as conn:
            row = await conn.fetchrow(
                "SELECT doc, version FROM products WHERE id = $1 OR slug = $1 LIMIT 1", product_id
            )
        if row is None:
            return None
        return row["doc"], row["version"]

    async def variants(self, ids: list[str]) -> list[dict[str, Any]]:
        async with self.pool.acquire() as conn:
            rows = await conn.fetch("SELECT id, doc FROM variants WHERE id = ANY($1::text[])", ids)
        by_id = {r["id"]: r["doc"] for r in rows}
        return [by_id[i] for i in ids if i in by_id]

    async def list_products(self, q: Query) -> dict[str, Any]:
        if q.sort not in SORTS:
            raise BadRequestError(f"unknown sort: {q.sort}")
        w = _base_where(q)
        order = SORTS[q.sort]
        if q.search_ids is not None and q.sort == "popular":
            # For search, "popular" means relevance first (order of search_ids), then popularity.
            w.args.append(q.search_ids)
            order = f"array_position(${len(w.args)}::text[], p.id), p.popularity DESC"
        w.args += [q.limit, q.offset]
        lim, off = len(w.args) - 1, len(w.args)
        async with self.pool.acquire() as conn:
            rows = await conn.fetch(
                f"SELECT p.tile, count(*) OVER () AS total FROM products p WHERE {w.sql()} "  # noqa: S608
                f"ORDER BY {order} LIMIT ${lim} OFFSET ${off}",
                *w.args,
            )
            total = rows[0]["total"] if rows else await self._count(conn, q)
            facets = await self._facets(conn, q)
        next_offset = q.offset + len(rows)
        return {
            "items": [r["tile"] for r in rows],
            "facets": facets,
            "total": total,
            "nextCursor": encode_cursor(next_offset) if next_offset < total else None,
        }

    async def _count(self, conn: PoolConnectionProxy[Any], q: Query) -> int:
        w = _base_where(q)
        return int(await conn.fetchval(f"SELECT count(*) FROM products p WHERE {w.sql()}", *w.args))  # noqa: S608

    async def _facets(self, conn: PoolConnectionProxy[Any], q: Query) -> list[dict[str, Any]]:
        """Counts per facet value. Each facet ignores its own filter, so selected values stay visible."""
        definitions: list[dict[str, Any]] = (
            await conn.fetchval("SELECT value FROM catalog_meta WHERE key = 'facets'") or []
        )
        out = []
        for d in definitions:
            code = d["code"]
            w = _base_where(q, skip_facet=code)
            w.args.append(code)
            rows = await conn.fetch(
                f"SELECT v AS value, count(*) AS n FROM products p, "  # noqa: S608
                f"jsonb_array_elements_text(p.facets -> ${len(w.args)}) v WHERE {w.sql()} GROUP BY v",
                *w.args,
            )
            counts = {r["value"]: r["n"] for r in rows}
            values = []
            for v in d.get("values", []):
                if counts.get(v["value"]):
                    item = {"value": v["value"], "label": v["label"], "count": counts[v["value"]]}
                    if "hex" in v:
                        item["hex"] = v["hex"]
                    values.append(item)
            if values:
                out.append({"code": code, "name": d["name"], "kind": d["kind"], "values": values})
        return out

    # ------------------------------------------------------------------ search

    async def search_ids(self, text: str, limit: int = 500) -> list[str]:
        """Product ids ranked by relevance. Postgres fallback for the shop's OpenSearch.

        Matches: all words in name/brand/properties (also with the keyboard layout fixed),
        trigram similarity for typos, and color number or color name of any variant.
        """
        variants = [normalize(text)]
        swapped = layout_swap(text)
        if swapped:
            variants.append(swapped)
        ranked: dict[str, float] = {}
        async with self.pool.acquire() as conn:
            for qtext in variants:
                toks = tokens(qtext)
                if not toks:
                    continue
                numbers = [t for t in toks if t.isdigit()]
                words = [t for t in toks if not t.isdigit()]
                # 1. Color number (optionally with product words): "облако 12", "12".
                if numbers:
                    rows = await conn.fetch(
                        """
                        SELECT DISTINCT v.product_id AS id
                        FROM variants v JOIN products p ON p.id = v.product_id
                        WHERE (v.color_number = ANY($1::text[]) OR ltrim(v.color_number, '0') = ANY($2::text[]))
                          AND (cardinality($3::text[]) = 0
                               OR (SELECT bool_and(p.search_text LIKE '%' || w || '%'
                                                   OR lower(v.color_label) LIKE '%' || w || '%')
                                   FROM unnest($3::text[]) w))
                        LIMIT $4
                        """,
                        numbers,
                        [n.lstrip("0") or "0" for n in numbers],
                        words,
                        limit,
                    )
                    for r in rows:
                        ranked[r["id"]] = max(ranked.get(r["id"], 0), 3.0)
                if not words:
                    continue
                # 2. All words present in product text.
                rows = await conn.fetch(
                    """
                    SELECT p.id, similarity(p.search_text, $2) AS s FROM products p
                    WHERE (SELECT bool_and(p.search_text LIKE '%' || w || '%') FROM unnest($1::text[]) w)
                    ORDER BY s DESC LIMIT $3
                    """,
                    words,
                    " ".join(words),
                    limit,
                )
                for r in rows:
                    ranked[r["id"]] = max(ranked.get(r["id"], 0), 2.0 + float(r["s"]))
                # 3. Color name ("пшеничный").
                rows = await conn.fetch(
                    """
                    SELECT DISTINCT v.product_id AS id FROM variants v
                    WHERE (SELECT bool_and(lower(v.color_label) LIKE '%' || w || '%') FROM unnest($1::text[]) w)
                    LIMIT $2
                    """,
                    words,
                    limit,
                )
                for r in rows:
                    ranked[r["id"]] = max(ranked.get(r["id"], 0), 1.5)
                # 4. Typos: word similarity on product text.
                if len(ranked) < 5:
                    rows = await conn.fetch(
                        """
                        SELECT p.id, word_similarity($1, p.search_text) AS s FROM products p
                        WHERE $1 <% p.search_text ORDER BY s DESC LIMIT $2
                        """,
                        " ".join(words),
                        limit,
                    )
                    for r in rows:
                        ranked[r["id"]] = max(ranked.get(r["id"], 0), float(r["s"]))
        return [pid for pid, _ in sorted(ranked.items(), key=lambda kv: -kv[1])][:limit]

    async def suggest(self, text: str, limit: int = 10) -> list[dict[str, Any]]:
        q = normalize(text)
        if not q:
            return []
        swapped = layout_swap(text)
        patterns = [q] + ([swapped] if swapped else [])
        out: list[dict[str, Any]] = []
        async with self.pool.acquire() as conn:
            for pat in patterns:
                like = pat.replace("\\", "").replace("%", "").replace("_", "") + "%"
                brands = await conn.fetch(
                    "SELECT DISTINCT brand FROM products WHERE lower(brand) LIKE $1 OR lower(brand) LIKE $2 "
                    "ORDER BY brand LIMIT 3",
                    like,
                    "% " + like,
                )
                out += [
                    {"kind": "brand", "label": r["brand"], "deeplink": f"hollywool://search?q={r['brand']}"}
                    for r in brands
                ]
                products = await conn.fetch(
                    "SELECT id, name FROM products WHERE search_text LIKE $1 ORDER BY popularity DESC LIMIT $2",
                    "%" + like,
                    limit,
                )
                out += [
                    {"kind": "product", "label": r["name"], "deeplink": f"hollywool://product/{r['id']}"}
                    for r in products
                ]
                colors = await conn.fetch(
                    """
                    SELECT v.id, v.product_id, v.color_label, p.name FROM variants v
                    JOIN products p ON p.id = v.product_id
                    WHERE v.color_number = $1 OR lower(v.color_label) LIKE $2
                    ORDER BY p.popularity DESC LIMIT 5
                    """,
                    pat,
                    "%" + like,
                )
                out += [
                    {
                        "kind": "color",
                        "label": f"{r['name']}, {r['color_label']}",
                        "deeplink": f"hollywool://product/{r['product_id']}?variant={r['id']}",
                    }
                    for r in colors
                ]
                if out:
                    break
        seen: set[tuple[str, str]] = set()
        unique = []
        for s in out:
            k = (s["kind"], s["label"])
            if k not in seen:
                seen.add(k)
                unique.append(s)
        return unique[:20]

    async def home(self) -> dict[str, Any]:
        async with self.pool.acquire() as conn:
            new = await conn.fetch("SELECT tile FROM products ORDER BY created_at DESC LIMIT 12")
            sale = await conn.fetch(
                "SELECT tile FROM products WHERE tile->'badges' ? 'sale' AND in_stock ORDER BY popularity DESC LIMIT 12"
            )
            popular = await conn.fetch("SELECT tile FROM products WHERE in_stock ORDER BY popularity DESC LIMIT 12")
            brands = await conn.fetch(
                "SELECT brand, count(*) AS n FROM products GROUP BY brand ORDER BY n DESC, brand LIMIT 12"
            )
        sections = await self.sections()
        blocks: list[dict[str, Any]] = [
            {
                "id": "sections",
                "kind": "section_grid",
                "title": "Каталог",
                "items": [
                    {"slug": s["slug"], "name": s["name"], "productCount": s.get("productCount", 0)} for s in sections
                ],
            },
            {
                "id": "new",
                "kind": "product_rail",
                "title": "Новинки",
                "deeplink": "hollywool://catalog?sort=new",
                "items": [r["tile"] for r in new],
            },
            {
                "id": "popular",
                "kind": "product_rail",
                "title": "Популярное",
                "items": [r["tile"] for r in popular],
            },
        ]
        if sale:
            blocks.append({"id": "sale", "kind": "product_rail", "title": "Скидки", "items": [r["tile"] for r in sale]})
        blocks.append(
            {
                "id": "brands",
                "kind": "brand_rail",
                "title": "Бренды",
                "items": [{"name": r["brand"], "productCount": r["n"]} for r in brands],
            }
        )
        return {"blocks": blocks}
