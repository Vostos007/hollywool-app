package catalog

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"slices"
	"strings"
	"time"
)

// Builds read-model rows (product card, tile, search text) from a catalog document.
// Input is the fixture format of tools/fixtures/generate_catalog.py, which is also the shape the
// Bitrix module export will use: {"product": <contract Product>, "meta": {...}}.

const tileSwatches = 6

type ProductRow struct {
	ID              string
	Slug            string
	Name            string
	Brand           string
	SectionPath     []string
	Doc             map[string]any
	Tile            Obj
	Facets          map[string][]string
	PriceMin        int64
	PricePer100gMin *int64
	InStock         bool
	Popularity      int64
	CreatedAt       time.Time
	SearchText      string
	Version         string
	Variants        []map[string]any
	ShopIDs         map[string]int64 // variant id -> shop (Bitrix offer) id, for checkout
}

func available(v map[string]any) bool {
	switch str(dig(v, "stock", "level")) {
	case "in_stock", "low", "preorder":
		return true
	}
	return false
}

// SortVariants puts available colors first, then orders by color number / option value.
func SortVariants(vs []map[string]any) {
	key := func(v map[string]any) (int, string) {
		num := str(dig(v, "swatch", "number"))
		if num == "" {
			if ov, ok := v["optionValues"].(map[string]any); ok {
				// Python takes the first value in insertion order; fixtures have at most one.
				for _, x := range ov {
					num = str(x)
					break
				}
			}
		}
		rank := 1
		if available(v) {
			rank = 0
		}
		return rank, zfill(num, 6)
	}
	slices.SortStableFunc(vs, func(a, b map[string]any) int {
		ra, ka := key(a)
		rb, kb := key(b)
		if ra != rb {
			return ra - rb
		}
		return strings.Compare(ka, kb)
	})
}

func zfill(s string, n int) string {
	if len(s) >= n {
		return s
	}
	return strings.Repeat("0", n-len(s)) + s
}

func BuildRow(item map[string]any) (ProductRow, error) {
	product, _ := item["product"].(map[string]any)
	meta, _ := item["meta"].(map[string]any)
	if product == nil || meta == nil {
		return ProductRow{}, fmt.Errorf("item without product/meta")
	}
	raw, _ := product["variants"].([]any)
	variants := make([]map[string]any, 0, len(raw))
	for _, v := range raw {
		if m, ok := v.(map[string]any); ok {
			variants = append(variants, m)
		}
	}
	if len(variants) == 0 {
		return ProductRow{}, fmt.Errorf("product %v has no variants", product["id"])
	}
	SortVariants(variants)
	sortedAny := make([]any, len(variants))
	for i, v := range variants {
		sortedAny[i] = v
	}
	product["variants"] = sortedAny

	var prices []int64
	var per100 []int64
	cheapest := variants[0]
	for _, v := range variants {
		p := num(dig(v, "price", "current", "amountMinor"))
		prices = append(prices, p)
		if p < num(dig(cheapest, "price", "current", "amountMinor")) {
			cheapest = v
		}
		if dig(v, "price", "per100g") != nil {
			per100 = append(per100, num(dig(v, "price", "per100g", "amountMinor")))
		}
	}
	// Python min() keeps the first minimum: same as the strict < above.
	tilePrice := copyPrice(cheapest["price"].(map[string]any))
	if len(uniq(prices)) > 1 {
		tilePrice = append(tilePrice, KV{"from", true})
	}
	inStock := false
	for _, v := range variants {
		if available(v) {
			inStock = true
			break
		}
	}
	swatches := []any{}
	for _, v := range variants {
		if s, ok := v["swatch"]; ok && s != nil && len(swatches) < tileSwatches {
			swatches = append(swatches, s)
		}
	}
	badges := meta["badges"]
	if badges == nil {
		badges = []any{}
	}
	shortFacts := meta["shortFacts"]
	if shortFacts == nil {
		shortFacts = map[string]any{}
	}
	tile := Obj{
		{"id", product["id"]},
		{"slug", product["slug"]},
		{"name", product["name"]},
		{"brand", strOr(product["brand"], "")},
		{"price", tilePrice},
		{"inStock", inStock},
		{"badges", badges},
		{"shortFacts", shortFacts},
		{"swatches", swatches},
		{"variantCount", len(variants)},
	}
	for _, v := range variants {
		if imgs, ok := v["images"].([]any); ok && len(imgs) > 0 {
			tile = append(tile, KV{"imageUrl", imgs[0]})
			break
		}
	}

	words := []string{str(product["name"]), strOr(product["brand"], "")}
	if props, ok := product["properties"].([]any); ok {
		for _, p := range props {
			words = append(words, str(dig(p, "value")))
		}
	}

	docBytes, err := Marshal(product) // map keys are sorted: stable version hash
	if err != nil {
		return ProductRow{}, err
	}
	sum := sha256.Sum256(docBytes)

	created, err := time.Parse(time.RFC3339, str(meta["createdAt"]))
	if err != nil {
		return ProductRow{}, fmt.Errorf("createdAt: %w", err)
	}
	facets := map[string][]string{}
	if f, ok := meta["facets"].(map[string]any); ok {
		for k, vs := range f {
			list := []string{}
			if arr, ok := vs.([]any); ok {
				for _, x := range arr {
					list = append(list, str(x))
				}
			}
			facets[k] = list
		}
	}
	section := []string{}
	if sp, ok := meta["sectionPath"].([]any); ok {
		for _, s := range sp {
			section = append(section, str(s))
		}
	}
	row := ProductRow{
		ID:          str(product["id"]),
		Slug:        str(product["slug"]),
		Name:        str(product["name"]),
		Brand:       strOr(product["brand"], ""),
		SectionPath: section,
		Doc:         product,
		Tile:        tile,
		Facets:      facets,
		PriceMin:    slices.Min(prices),
		InStock:     inStock,
		Popularity:  num(meta["popularity"]),
		CreatedAt:   created,
		SearchText:  Normalize(strings.Join(words, " ")),
		Version:     hex.EncodeToString(sum[:])[:16],
		Variants:    variants,
	}
	if ids, ok := meta["shopIds"].(map[string]any); ok {
		row.ShopIDs = make(map[string]int64, len(ids))
		for k, v := range ids {
			if n := num(v); n > 0 {
				row.ShopIDs[k] = n
			}
		}
	}
	if len(per100) > 0 {
		m := slices.Min(per100)
		row.PricePer100gMin = &m
	}
	return row, nil
}

func copyPrice(p map[string]any) Obj {
	// Keep the contract's key order for the tile price.
	order := []string{"current", "old", "from", "per100g", "per100m", "unitLabel"}
	out := Obj{}
	for _, k := range order {
		if v, ok := p[k]; ok {
			out = append(out, KV{k, v})
		}
	}
	return out
}

func uniq(xs []int64) map[int64]struct{} {
	m := map[int64]struct{}{}
	for _, x := range xs {
		m[x] = struct{}{}
	}
	return m
}

func dig(v any, path ...string) any {
	for _, p := range path {
		m, ok := v.(map[string]any)
		if !ok {
			return nil
		}
		v = m[p]
	}
	return v
}

func str(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case json.Number:
		return x.String()
	case nil:
		return ""
	default:
		return fmt.Sprint(x)
	}
}

func strOr(v any, def string) string {
	if s, ok := v.(string); ok {
		return s
	}
	return def
}

func num(v any) int64 {
	switch x := v.(type) {
	case json.Number:
		if i, err := x.Int64(); err == nil {
			return i
		}
		f, _ := x.Float64()
		return int64(f)
	case float64:
		return int64(x)
	case int64:
		return x
	case int:
		return int64(x)
	}
	return 0
}
