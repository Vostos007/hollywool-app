"""Query normalization: case, ё, and wrong keyboard layout (ghzlf -> пряжа)."""

import re

_EN = "`qwertyuiop[]asdfghjkl;'zxcvbnm,./"
_RU = "ёйцукенгшщзхъфывапролджэячсмитьбю."
_EN_TO_RU = str.maketrans(_EN, _RU)
_RU_TO_EN = str.maketrans(_RU, _EN)

_TOKEN_RE = re.compile(r"[0-9a-zа-я]+")


def normalize(text: str) -> str:
    return text.lower().replace("ё", "е").strip()


def tokens(text: str) -> list[str]:
    return _TOKEN_RE.findall(normalize(text))


def layout_swap(text: str) -> str | None:
    """Return the query retyped in the other layout, or None if it would not change anything useful."""
    low = text.lower()
    latin = sum(1 for c in low if "a" <= c <= "z")
    cyr = sum(1 for c in low if "а" <= c <= "я" or c == "ё")
    if latin and not cyr:
        swapped = low.translate(_EN_TO_RU)
    elif cyr and not latin:
        swapped = low.translate(_RU_TO_EN)
    else:
        return None
    return normalize(swapped) if swapped != low else None
