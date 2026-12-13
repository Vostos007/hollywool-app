# Synthetic fixtures

`generate_catalog.py` builds a deterministic, fully invented yarn-shop catalog in the shape of the mobile API contract:
sections, facet dictionary and products with all variants (one color = one variant, palettes from 3 to 100 colors,
stock levels, sales, price per 100 g / 100 m). Standard library only.

| Size | Products | Variants | Used by |
|---|---|---|---|
| `demo` | 48 | ~1 300 | app demo mode (`mobile/assets/demo/catalog.json`), BFF tests on every PR |
| `full` | 290 | ~8 000 | nightly BFF tests, local stand |

```bash
python tools/fixtures/generate_catalog.py --size demo -o mobile/assets/demo/catalog.json
```

CI fails if the committed demo catalog differs from the generator output. Never put real catalog data here.
