#!/usr/bin/env python3
"""Synthetic yarn-shop catalog generator.

Produces a deterministic catalog in the shape of the mobile API contract
(contracts/mobile-api/openapi.yaml): sections, facet definitions and products
with all variants. One color = one variant, palettes up to ~100 colors.

All brands, names and numbers are invented. Never put real catalog data here.

Usage:
    python tools/fixtures/generate_catalog.py --size full  -o catalog.json
    python tools/fixtures/generate_catalog.py --size demo  -o mobile/assets/demo/catalog.json

Standard library only, so it runs anywhere without installing anything.
"""

from __future__ import annotations

import argparse
import colorsys
import json
import random
import sys
from datetime import UTC, datetime, timedelta
from pathlib import Path

FORMAT_VERSION = 1
BASE_DATE = datetime(2026, 12, 1, tzinfo=UTC)

SIZES = {
    # yarn lines, needle products, accessory products
    "demo": (36, 6, 6),
    "full": (190, 60, 40),
}

# ---------------------------------------------------------------------------
# Dictionaries (all invented)
# ---------------------------------------------------------------------------

BRANDS = [
    ("northwind", "Northwind Yarns", "Норвегия"),
    ("alpaka-lab", "Alpaka Lab", "Перу"),
    ("severnaya-nit", "Северная нить", "Россия"),
    ("merino-bay", "Merino Bay", "Новая Зеландия"),
    ("bosco-filati", "Bosco Filati", "Италия"),
    ("lumi-garn", "Lumi Garn", "Дания"),
    ("kumo-ito", "Kumo Ito", "Япония"),
    ("andes-loom", "Andes Loom", "Боливия"),
    ("baltic-wool", "Baltic Wool", "Латвия"),
    ("fil-de-lune", "Fil de Lune", "Франция"),
    ("tundra-knit", "Tundra Knit", "Исландия"),
    ("sunny-cotton", "Sunny Cotton", "Турция"),
]

LINE_WORDS = [
    "Облако", "Туман", "Пух", "Зефир", "Вереск", "Фьорд", "Сияние", "Бриз", "Лён",
    "Нежность", "Снежок", "Бархат", "Ракушка", "Кашемир", "Лагуна", "Сказка", "Ветер",
    "Ирис", "Мох", "Тайга", "Шёпот", "Росинка", "Капель", "Луна", "Шёлк", "Перо",
]
LINE_SUFFIXES = ["", " Soft", " Light", " Chunky", " Tweed", " Lux", " Fine", " Mohair", " Silk", " Classic"]

# (code, label, kind words in the name)
FIBERS = [
    ("merino", "Меринос"),
    ("wool", "Шерсть"),
    ("alpaca", "Альпака"),
    ("mohair", "Мохер"),
    ("silk", "Шёлк"),
    ("cotton", "Хлопок"),
    ("linen", "Лён"),
    ("cashmere", "Кашемир"),
    ("polyamide", "Полиамид"),
    ("viscose", "Вискоза"),
]

# code, label, grams, meters range, needle range
THICKNESS = [
    ("lace", "Очень тонкая", 25, (350, 420), (2.0, 3.0)),
    ("fine", "Тонкая", 50, (200, 260), (2.5, 3.5)),
    ("light", "Средне-тонкая", 50, (150, 200), (3.0, 4.0)),
    ("medium", "Средняя", 50, (90, 150), (4.0, 5.0)),
    ("bulky", "Толстая", 100, (80, 130), (5.5, 8.0)),
    ("super-bulky", "Очень толстая", 100, (40, 80), (8.0, 12.0)),
]

SEASONS = [("winter", "Зима"), ("demi", "Демисезон"), ("summer", "Лето"), ("all", "Всесезон")]

YARN_TYPES = [
    ("classic", "Классическая"),
    ("melange", "Меланж"),
    ("gradient", "Секционное крашение"),
    ("boucle", "Буклированная"),
    ("tweed", "Твид"),
    ("fluffy", "Пушистая"),
]

COLOR_FAMILIES = [
    ("white", "Белый", "#F5F2EA"),
    ("beige", "Бежевый", "#D9C3A0"),
    ("brown", "Коричневый", "#7A5233"),
    ("yellow", "Жёлтый", "#E8C547"),
    ("orange", "Оранжевый", "#E07B39"),
    ("red", "Красный", "#B8312F"),
    ("pink", "Розовый", "#E89CB2"),
    ("purple", "Фиолетовый", "#7B4B94"),
    ("blue", "Синий", "#2F5DA8"),
    ("cyan", "Голубой", "#7CB7D9"),
    ("green", "Зелёный", "#4C8A4A"),
    ("grey", "Серый", "#8C8C8C"),
    ("black", "Чёрный", "#222222"),
]

# Base color names per family; combined with modifiers to reach 100+ distinct names.
COLOR_NAMES = {
    "white": ["Молочный", "Снежный", "Сливочный", "Жемчужный", "Ванильный"],
    "beige": ["Песочный", "Льняной", "Овсяный", "Карамельный", "Пшеничный", "Кремовый"],
    "brown": ["Шоколадный", "Кофейный", "Ореховый", "Каштановый", "Корица", "Табачный"],
    "yellow": ["Лимонный", "Горчичный", "Медовый", "Шафрановый", "Янтарный"],
    "orange": ["Мандариновый", "Терракотовый", "Тыквенный", "Абрикосовый", "Ржавый"],
    "red": ["Вишнёвый", "Брусничный", "Гранатовый", "Кирпичный", "Маковый", "Бордовый"],
    "pink": ["Пудровый", "Фуксия", "Малиновый", "Пыльная роза", "Коралловый", "Фламинго"],
    "purple": ["Лавандовый", "Сливовый", "Черничный", "Сиреневый", "Баклажан", "Аметист"],
    "blue": ["Индиго", "Васильковый", "Джинсовый", "Морской", "Сапфировый", "Полночь"],
    "cyan": ["Небесный", "Бирюзовый", "Мятный", "Аквамарин", "Ледяной"],
    "green": ["Оливковый", "Изумрудный", "Шалфей", "Хвойный", "Фисташковый", "Болотный", "Мох"],
    "grey": ["Графитовый", "Пепельный", "Стальной", "Дымчатый", "Туманный", "Серебристый"],
    "black": ["Чёрный", "Антрацит", "Угольный"],
}
COLOR_MODIFIERS = ["", "Светлый ", "Тёмный ", "Пыльный ", "Яркий ", "Глубокий "]

NEEDLE_KINDS = [
    ("Спицы круговые", "spitsy-krugovye", "circular", "needles"),
    ("Спицы чулочные", "spitsy-chulochnye", "dpn", "needles"),
    ("Крючок", "kryuchok", "hook", "hooks"),
]
NEEDLE_MATERIALS = ["бамбук", "берёза", "металл", "карбон", "латунь"]

ACCESSORIES = [
    "Маркеры для вязания", "Счётчик рядов", "Игла для сшивания", "Сантиметровая лента",
    "Мешочек для проекта", "Ножницы-аист", "Блокаторы для вязания", "Булавки для блокировки",
    "Органайзер для спиц", "Помпон из меха", "Бирки ручной работы", "Моталка для пряжи",
]

TRANSLIT = str.maketrans(
    {
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh",
        "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
        "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts",
        "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu",
        "я": "ya",
    }
)


def slugify(text: str) -> str:
    out = text.lower().translate(TRANSLIT)
    chars = [c if c.isalnum() and c.isascii() else "-" for c in out]
    slug = "".join(chars)
    while "--" in slug:
        slug = slug.replace("--", "-")
    return slug.strip("-")


def money(kopecks: int) -> dict:
    return {"amountMinor": int(kopecks), "currency": "RUB"}


def jitter_hex(rng: random.Random, base_hex: str, modifier: str) -> str:
    r, g, b = (int(base_hex[i : i + 2], 16) / 255 for i in (1, 3, 5))
    h, lightness, s = colorsys.rgb_to_hls(r, g, b)
    h = (h + rng.uniform(-0.03, 0.03)) % 1.0
    lightness += rng.uniform(-0.08, 0.08)
    s += rng.uniform(-0.1, 0.1)
    if modifier == "Светлый ":
        lightness += 0.18
    elif modifier == "Тёмный ":
        lightness -= 0.18
    elif modifier == "Пыльный ":
        s -= 0.25
    elif modifier == "Яркий ":
        s += 0.25
    elif modifier == "Глубокий ":
        lightness -= 0.1
        s += 0.1
    lightness = min(max(lightness, 0.06), 0.96)
    s = min(max(s, 0.0), 1.0)
    r, g, b = colorsys.hls_to_rgb(h, lightness, s)
    return "#{:02X}{:02X}{:02X}".format(round(r * 255), round(g * 255), round(b * 255))


def build_color_pool(rng: random.Random) -> list[dict]:
    """All distinct color names with family and base hex, shuffled once."""
    pool = []
    family_hex = {code: hx for code, _, hx in COLOR_FAMILIES}
    for family, names in COLOR_NAMES.items():
        for name in names:
            for mod in COLOR_MODIFIERS:
                label = f"{mod}{name.lower()}" if mod else name
                pool.append({"family": family, "label": label[0].upper() + label[1:], "mod": mod,
                             "base": family_hex[family]})
    rng.shuffle(pool)
    return pool


def make_stock(rng: random.Random) -> tuple[dict, int]:
    roll = rng.random()
    if roll < 0.14:
        qty = 0
    elif roll < 0.30:
        qty = rng.randint(1, 5)
    else:
        qty = rng.randint(6, 90)
    if qty == 0:
        info = {"level": "out_of_stock", "quantity": None, "restockDate": None, "maxOrderQuantity": 0}
        if rng.random() < 0.3:
            info["restockDate"] = (BASE_DATE + timedelta(days=rng.randint(7, 45))).date().isoformat()
    elif qty <= 5:
        info = {"level": "low", "quantity": qty, "restockDate": None, "maxOrderQuantity": qty}
    else:
        info = {"level": "in_stock", "quantity": None, "restockDate": None, "maxOrderQuantity": min(qty, 50)}
    return info, qty


def price_info(price: int, old: int | None, weight_g: float | None, length_m: float | None,
               unit: str, from_: bool = False) -> dict:
    info: dict = {"current": money(price), "unitLabel": unit}
    if old:
        info["old"] = money(old)
    if from_:
        info["from"] = True
    if weight_g:
        info["per100g"] = money(round(price * 100 / weight_g))
    if length_m:
        info["per100m"] = money(round(price * 100 / length_m))
    return info


def round_price(rub: float) -> int:
    """Price in kopecks, whole rubles ending in 9 like a shop does (679 ₽)."""
    return (max(int(round(rub / 10)), 1) * 10 - 1) * 100


# ---------------------------------------------------------------------------
# Builders
# ---------------------------------------------------------------------------


def build_sections(counts: dict[str, int]) -> list[dict]:
    def sec(slug: str, name: str, children: list[dict] | None = None) -> dict:
        node = {"id": f"s-{slug}", "slug": slug, "name": name, "imageUrl": None,
                "productCount": counts.get(slug, 0)}
        if children:
            node["children"] = children
            node["productCount"] = sum(c["productCount"] for c in children) + counts.get(slug, 0)
        return node

    return [
        sec("pryazha", "Пряжа", [
            sec("pryazha-zima", "Для зимних изделий"),
            sec("pryazha-leto", "Летняя пряжа"),
            sec("pryazha-vsesezon", "На любой сезон"),
        ]),
        sec("instrumenty", "Инструменты", [
            sec("spitsy", "Спицы"),
            sec("kryuchki", "Крючки"),
        ]),
        sec("aksessuary", "Аксессуары"),
    ]


def yarn_section(season: str) -> str:
    return {"winter": "pryazha-zima", "demi": "pryazha-zima", "summer": "pryazha-leto"}.get(season, "pryazha-vsesezon")


def build_yarn(rng: random.Random, idx: int, color_pool: list[dict], used_names: set[str]) -> dict:
    brand_code, brand, country = BRANDS[idx % len(BRANDS)]
    for _ in range(50):
        line = rng.choice(LINE_WORDS) + rng.choice(LINE_SUFFIXES)
        name = f"{brand} {line}"
        if name not in used_names:
            break
    used_names.add(name)

    th_code, th_label, grams, m_range, needles = rng.choice(THICKNESS)
    meters = rng.randrange(m_range[0], m_range[1] + 1, 5)
    season_code, season_label = rng.choice(SEASONS)
    if th_code in ("bulky", "super-bulky") and season_code == "summer":
        season_code, season_label = "winter", "Зима"
    yarn_type, yarn_type_label = rng.choice(YARN_TYPES)

    fibers = rng.sample(FIBERS, k=rng.choice([1, 2, 2, 3]))
    if season_code == "summer":
        fibers[0] = rng.choice([f for f in FIBERS if f[0] in ("cotton", "linen", "viscose", "silk")])
        fibers = list({f[0]: f for f in fibers}.values())
    shares = sorted((rng.randint(10, 80) for _ in fibers), reverse=True)
    total = sum(shares)
    pct = [round(s * 100 / total) for s in shares]
    pct[0] += 100 - sum(pct)
    composition = ", ".join(f"{p}% {f[1].lower()}" for f, p in zip(fibers, pct, strict=True))

    # Palette size: most lines 15-50 colors, some huge (up to 100), some tiny.
    roll = rng.random()
    if roll < 0.12:
        n_colors = rng.randint(70, 100)
    elif roll < 0.25:
        n_colors = rng.randint(3, 10)
    else:
        n_colors = rng.randint(15, 50)

    fiber_cost = {"cashmere": 4.0, "silk": 2.6, "mohair": 2.0, "alpaca": 1.8, "merino": 1.5}
    k = max(fiber_cost.get(f[0], 1.0) for f in fibers)
    base_rub = rng.uniform(180, 520) * k * (grams / 50) ** 0.85
    price = round_price(base_rub)
    on_sale = rng.random() < 0.18
    old_price = round_price(base_rub * rng.uniform(1.15, 1.4)) if on_sale else None

    pid = f"p-{idx + 1:04d}"
    slug = slugify(name)
    start = rng.randrange(0, len(color_pool))
    numbers = rng.sample(range(1, 400), n_colors) if n_colors > 60 else sorted(rng.sample(range(1, 120), n_colors))
    multicolor = yarn_type in ("melange", "gradient", "tweed")

    variants = []
    color_values = []
    for i in range(n_colors):
        c = color_pool[(start + i * 7) % len(color_pool)]
        num = f"{numbers[i]:02d}" if numbers[i] < 100 else str(numbers[i])
        hexes = [jitter_hex(rng, c["base"], c["mod"])]
        if multicolor:
            other = rng.choice(COLOR_FAMILIES)[2] if yarn_type == "gradient" else hexes[0]
            hexes.append(jitter_hex(rng, other, "Светлый " if yarn_type != "gradient" else ""))
        label = f"{num} {c['label']}"
        swatch = {"label": label, "number": num, "hex": hexes, "colorFamily": c["family"]}
        stock, qty = make_stock(rng)
        vid = f"v-{idx + 1:04d}-{num}"
        variants.append({
            "id": vid,
            "productId": pid,
            "sku": f"HW-{idx + 1:04d}-{num}",
            "name": f"{name}, {label}",
            "optionValues": {"color": num},
            "swatch": swatch,
            "weightG": grams,
            "lengthM": meters,
            "price": price_info(price, old_price, grams, meters, "за моток"),
            "stock": stock,
            "dyeLot": None,
            "images": [],
            "barcode": f"46{rng.randrange(10**10, 10**11)}",
            "bonusRate": 0.10 if brand_code in ("northwind", "kumo-ito") else 0.05,
            "discontinued": qty == 0 and rng.random() < 0.15,
        })
        color_values.append({"value": num, "label": label, "swatch": swatch})

    variants.sort(key=lambda v: v["swatch"]["number"].zfill(3))
    color_values.sort(key=lambda v: v["value"].zfill(3))
    in_stock_total = sum(1 for v in variants if v["stock"]["level"] != "out_of_stock")

    badges = []
    created = BASE_DATE - timedelta(days=rng.randint(0, 900))
    if (BASE_DATE - created).days < 60:
        badges.append("new")
    if on_sale:
        badges.append("sale")
    if 0 < in_stock_total <= 2:
        badges.append("last_skein")
    if rng.random() < 0.1:
        badges.append("free_pattern")
    if brand_code in ("northwind", "kumo-ito"):
        badges.append("double_bonus")

    product = {
        "id": pid,
        "slug": slug,
        "name": name,
        "brand": brand,
        "section": yarn_section(season_code),
        "descriptionHtml": (
            f"<p>{name} — {yarn_type_label.lower()} пряжа из смеси «{composition}». "
            f"Моток {grams} г / {meters} м, подходит для спиц {needles[0]}–{needles[1]} мм.</p>"
            "<p>Синтетическое описание для тестов.</p>"
        ),
        "careHtml": "<p>Ручная стирка при 30 °C, сушить в расправленном виде.</p>",
        "videoUrls": [],
        "rating": {"average": round(rng.uniform(3.8, 5.0), 1), "count": rng.randint(0, 140)},
        "properties": [
            {"name": "Бренд", "value": brand},
            {"name": "Страна", "value": country},
            {"name": "Состав", "value": composition},
            {"name": "Вес мотка", "value": f"{grams} г"},
            {"name": "Длина нити", "value": f"{meters} м"},
            {"name": "Толщина", "value": th_label},
            {"name": "Спицы", "value": f"{needles[0]}–{needles[1]} мм"},
            {"name": "Сезон", "value": season_label},
            {"name": "Вид пряжи", "value": yarn_type_label},
        ],
        "options": [{"code": "color", "name": "Цвет", "values": color_values}],
        "variants": variants,
        "relatedProductIds": [],
        "patternIds": [],
    }
    meta = {
        "kind": "yarn",
        "sectionPath": ["pryazha", product["section"]],
        "popularity": rng.randint(0, 1000),
        "createdAt": created.isoformat(),
        "badges": badges,
        "shortFacts": {
            "composition": composition,
            "skein": f"{grams} г / {meters} м",
            "needles": f"{needles[0]}–{needles[1]} мм",
        },
        "facets": {
            "brand": [brand_code],
            "thickness": [th_code],
            "composition": [f[0] for f in fibers],
            "season": [season_code],
            "yarnType": [yarn_type],
            "country": [slugify(country)],
            "colorFamily": sorted({v["swatch"]["colorFamily"] for v in variants}),
        },
    }
    return {"product": product, "meta": meta}


def build_needles(rng: random.Random, idx: int, pid_num: int) -> dict:
    kind, _kind_slug, _code, section = NEEDLE_KINDS[idx % len(NEEDLE_KINDS)]
    brand_code, brand, country = BRANDS[(idx * 5) % len(BRANDS)]
    material = rng.choice(NEEDLE_MATERIALS)
    length = rng.choice([40, 60, 80, 100]) if "круговые" in kind else rng.choice([15, 20])
    name = f"{kind} {brand}, {material}" + (f", {length} см" if section == "needles" else "")
    pid = f"p-{pid_num:04d}"
    sizes = [x / 10 for x in range(20, 105, 5)] if section == "needles" else [x / 10 for x in range(15, 85, 5)]
    base = round_price(rng.uniform(250, 1400) * (1.6 if material in ("карбон", "латунь") else 1.0))
    variants = []
    values = []
    for s in sizes:
        label = f"{s:.1f} мм".replace(".", ",")
        code = f"{s:.1f}"
        stock, _ = make_stock(rng)
        vid = f"v-{pid_num:04d}-{code.replace('.', '')}"
        price = base + int(s * 1000) // 100 * 100
        variants.append({
            "id": vid, "productId": pid, "sku": f"HW-{pid_num:04d}-{code}", "name": f"{name}, {label}",
            "optionValues": {"size": code}, "price": price_info(price, None, None, None, "за шт."),
            "stock": stock, "dyeLot": None, "images": [], "barcode": f"46{rng.randrange(10**10, 10**11)}",
            "bonusRate": 0.05, "discontinued": False,
        })
        values.append({"value": code, "label": label})
    sub = "spitsy" if section == "needles" else "kryuchki"
    product = {
        "id": pid, "slug": slugify(name), "name": name, "brand": brand, "section": sub,
        "descriptionHtml": f"<p>{name}. Синтетическое описание для тестов.</p>", "videoUrls": [],
        "rating": {"average": round(rng.uniform(4.0, 5.0), 1), "count": rng.randint(0, 60)},
        "properties": [{"name": "Бренд", "value": brand}, {"name": "Материал", "value": material},
                       {"name": "Страна", "value": country}],
        "options": [{"code": "size", "name": "Размер", "values": values}],
        "variants": variants, "relatedProductIds": [], "patternIds": [],
    }
    min_price = min(v["price"]["current"]["amountMinor"] for v in variants)
    meta = {
        "kind": "tool", "sectionPath": ["instrumenty", sub], "popularity": rng.randint(0, 600),
        "createdAt": (BASE_DATE - timedelta(days=rng.randint(0, 900))).isoformat(),
        "badges": [], "shortFacts": {"material": material},
        "facets": {"brand": [brand_code], "country": [slugify(country)]},
        "minPrice": min_price,
    }
    return {"product": product, "meta": meta}


def build_accessory(rng: random.Random, idx: int, pid_num: int) -> dict:
    title = ACCESSORIES[idx % len(ACCESSORIES)]
    brand_code, brand, country = BRANDS[(idx * 3 + 1) % len(BRANDS)]
    name = f"{title} {brand}" if idx < len(ACCESSORIES) else f"{title} {brand} №{idx // len(ACCESSORIES) + 1}"
    pid = f"p-{pid_num:04d}"
    price = round_price(rng.uniform(90, 900))
    stock, _ = make_stock(rng)
    variant = {
        "id": f"v-{pid_num:04d}-1", "productId": pid, "sku": f"HW-{pid_num:04d}-1", "name": name,
        "optionValues": {}, "price": price_info(price, None, None, None, "за шт."), "stock": stock,
        "dyeLot": None, "images": [], "barcode": f"46{rng.randrange(10**10, 10**11)}", "bonusRate": 0.05,
        "discontinued": False,
    }
    product = {
        "id": pid, "slug": slugify(name), "name": name, "brand": brand, "section": "aksessuary",
        "descriptionHtml": f"<p>{name}. Синтетическое описание для тестов.</p>", "videoUrls": [],
        "rating": {"average": round(rng.uniform(4.0, 5.0), 1), "count": rng.randint(0, 40)},
        "properties": [{"name": "Бренд", "value": brand}, {"name": "Страна", "value": country}],
        "options": [], "variants": [variant], "relatedProductIds": [], "patternIds": [],
    }
    meta = {
        "kind": "accessory", "sectionPath": ["aksessuary"], "popularity": rng.randint(0, 400),
        "createdAt": (BASE_DATE - timedelta(days=rng.randint(0, 900))).isoformat(),
        "badges": [], "shortFacts": {}, "facets": {"brand": [brand_code], "country": [slugify(country)]},
    }
    return {"product": product, "meta": meta}


def facet_definitions(products: list[dict]) -> list[dict]:
    """Facet dictionary (code, name, kind, value labels). Counts are computed by the server."""
    used: dict[str, set[str]] = {}
    for p in products:
        for code, values in p["meta"]["facets"].items():
            used.setdefault(code, set()).update(values)

    def values(pairs, code):
        return [{"value": v, "label": label} for v, label in pairs if v in used.get(code, set())]

    countries = sorted({(slugify(c), c) for _, _, c in BRANDS}, key=lambda x: x[1])
    return [
        {"code": "brand", "name": "Бренд", "kind": "list", "values": values([(b[0], b[1]) for b in BRANDS], "brand")},
        {"code": "colorFamily", "name": "Цвет", "kind": "color",
         "values": [{"value": c, "label": label, "hex": hx} for c, label, hx in COLOR_FAMILIES
                    if c in used.get("colorFamily", set())]},
        {"code": "composition", "name": "Состав", "kind": "list", "values": values(FIBERS, "composition")},
        {"code": "thickness", "name": "Толщина", "kind": "list",
         "values": values([(t[0], t[1]) for t in THICKNESS], "thickness")},
        {"code": "season", "name": "Сезон", "kind": "list", "values": values(SEASONS, "season")},
        {"code": "yarnType", "name": "Вид пряжи", "kind": "list", "values": values(YARN_TYPES, "yarnType")},
        {"code": "country", "name": "Страна", "kind": "list", "values": values(countries, "country")},
    ]


def generate(size: str = "demo", seed: int = 20261213) -> dict:
    n_yarn, n_needles, n_acc = SIZES[size]
    rng = random.Random(seed)
    pool = build_color_pool(rng)
    used: set[str] = set()
    items = [build_yarn(rng, i, pool, used) for i in range(n_yarn)]
    num = n_yarn
    for i in range(n_needles):
        num += 1
        items.append(build_needles(rng, i, num))
    for i in range(n_acc):
        num += 1
        items.append(build_accessory(rng, i, num))

    seen_slugs: set[str] = set()
    for it in items:
        product = it["product"]
        base, n = product["slug"], 2
        while product["slug"] in seen_slugs:
            product["slug"] = f"{base}-{n}"
            n += 1
        seen_slugs.add(product["slug"])

    # Invented shop ids (Bitrix offer ids in production): the BFF sends them to the shop module at checkout.
    shop_id = 700000
    for it in items:
        ids = {}
        for v in it["product"]["variants"]:
            shop_id += 1
            ids[v["id"]] = shop_id
        it["meta"]["shopIds"] = ids

    counts: dict[str, int] = {}
    for it in items:
        leaf = it["meta"]["sectionPath"][-1]
        counts[leaf] = counts.get(leaf, 0) + 1

    return {
        "format": FORMAT_VERSION,
        "generator": "tools/fixtures/generate_catalog.py",
        "seed": seed,
        "size": size,
        "synthetic": True,
        "sections": build_sections(counts),
        "facets": facet_definitions(items),
        "products": items,
    }


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--size", choices=sorted(SIZES), default="demo")
    ap.add_argument("--seed", type=int, default=20261213)
    ap.add_argument("-o", "--output", type=Path, help="Output file (default: stdout)")
    args = ap.parse_args(argv)
    data = generate(args.size, args.seed)
    text = json.dumps(data, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(text, encoding="utf-8")
        n_var = sum(len(p["product"]["variants"]) for p in data["products"])
        print(f"{args.output}: {len(data['products'])} products, {n_var} variants", file=sys.stderr)
    else:
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
