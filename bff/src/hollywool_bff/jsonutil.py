"""JSON encoding with the standard library only.

orjson was dropped (13.12.2026): versions up to 3.13.0 carry heap-overflow and key-collision advisories
(PYSEC-2026-4403..4406) with no fixed release. The catalog is small and responses are cached in Valkey,
so the stdlib encoder is fast enough. Output is compact UTF-8, the same bytes orjson produced.
"""

import json
from typing import Any

_encoder = json.JSONEncoder(ensure_ascii=False, separators=(",", ":"), allow_nan=False)
_sorted_encoder = json.JSONEncoder(ensure_ascii=False, separators=(",", ":"), allow_nan=False, sort_keys=True)


def dumps(value: Any, *, sort_keys: bool = False) -> bytes:
    return (_sorted_encoder if sort_keys else _encoder).encode(value).encode("utf-8")


def dumps_str(value: Any) -> str:
    return _encoder.encode(value)


def loads(data: bytes | str) -> Any:
    return json.loads(data)
