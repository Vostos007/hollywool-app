"""Synthetic catalog generator: deterministic, contract-shaped, realistic palette sizes."""

from typing import Any

from .conftest import _load_generator
from .contract import SPEC_URI, _registry


def test_deterministic() -> None:
    gen = _load_generator()
    assert gen.generate("demo") == gen.generate("demo")


def test_products_match_contract(catalog: dict[str, Any]) -> None:
    from jsonschema import Draft202012Validator

    validator = Draft202012Validator({"$ref": SPEC_URI + "#/components/schemas/Product"}, registry=_registry())
    for item in catalog["products"]:
        validator.validate(item["product"])


def test_palettes(catalog: dict[str, Any]) -> None:
    yarn = [it["product"] for it in catalog["products"] if it["meta"]["kind"] == "yarn"]
    sizes = [len(p["variants"]) for p in yarn]
    assert max(sizes) <= 100
    assert max(sizes) >= 60, "at least one big palette to test the UI"
    for p in yarn:
        numbers = [v["swatch"]["number"] for v in p["variants"]]
        labels = [v["swatch"]["label"] for v in p["variants"]]
        assert len(set(numbers)) == len(numbers), p["name"]
        assert len(set(labels)) == len(labels), p["name"]
        assert all(v["price"]["per100g"]["amountMinor"] > 0 for v in p["variants"])


def test_ids_unique(catalog: dict[str, Any]) -> None:
    pids = [it["product"]["id"] for it in catalog["products"]]
    vids = [v["id"] for it in catalog["products"] for v in it["product"]["variants"]]
    slugs = [it["product"]["slug"] for it in catalog["products"]]
    assert len(set(pids)) == len(pids)
    assert len(set(vids)) == len(vids)
    assert len(set(slugs)) == len(slugs)
