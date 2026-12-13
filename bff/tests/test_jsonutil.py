"""Stdlib JSON encoder keeps the wire format: compact, UTF-8, no NaN."""

import importlib.util

import pytest

from hollywool_bff import jsonutil


def test_compact_utf8() -> None:
    assert jsonutil.dumps({"a": [1, "Пряжа"], "b": None}) == '{"a":[1,"Пряжа"],"b":null}'.encode()


def test_sorted_for_etag() -> None:
    assert jsonutil.dumps({"b": 1, "a": 2}, sort_keys=True) == b'{"a":2,"b":1}'


def test_rejects_nan() -> None:
    with pytest.raises(ValueError):
        jsonutil.dumps({"x": float("nan")})


def test_orjson_is_not_a_dependency() -> None:
    # orjson <= 3.13.0 has unfixed advisories (PYSEC-2026-4403..4406); keep it out until a fixed release.
    assert importlib.util.find_spec("orjson") is None
