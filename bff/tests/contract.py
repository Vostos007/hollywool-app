"""Validate responses against contracts/mobile-api/openapi.yaml (OpenAPI 3.1 = JSON Schema 2020-12)."""

from functools import cache
from pathlib import Path
from typing import Any

import yaml
from jsonschema import Draft202012Validator
from referencing import Registry, Resource
from referencing.jsonschema import DRAFT202012

SPEC_PATH = Path(__file__).resolve().parents[2] / "contracts" / "mobile-api" / "openapi.yaml"
SPEC_URI = "urn:hollywool:mobile-api"


@cache
def spec() -> dict[str, Any]:
    with SPEC_PATH.open(encoding="utf-8") as f:
        data: dict[str, Any] = yaml.safe_load(f)
    return data


@cache
def _registry() -> Registry:
    return Registry().with_resource(SPEC_URI, Resource.from_contents(spec(), default_specification=DRAFT202012))


def response_schema(path: str, method: str = "get", status: str = "200") -> dict[str, Any]:
    op = spec()["paths"][path][method]
    resp = op["responses"][status]
    if "$ref" in resp:
        name = resp["$ref"].rsplit("/", 1)[-1]
        resp = spec()["components"]["responses"][name]
    content = resp["content"]
    media = content.get("application/json") or content.get("application/problem+json")
    schema: dict[str, Any] = media["schema"]
    return schema


def validate(path: str, body: Any, method: str = "get", status: str = "200") -> None:
    schema = _rebase(response_schema(path, method, status))
    Draft202012Validator(schema, registry=_registry()).validate(body)


def _rebase(node: Any) -> Any:
    """Point local refs (#/components/...) at the registered spec URI."""
    if isinstance(node, dict):
        return {k: (SPEC_URI + v if k == "$ref" and v.startswith("#") else _rebase(v)) for k, v in node.items()}
    if isinstance(node, list):
        return [_rebase(v) for v in node]
    return node
