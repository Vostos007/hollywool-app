package catalog

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// DecodeCatalog parses a catalog fixture. Numbers stay json.Number so prices are exact integers.
func DecodeCatalog(data []byte) (map[string]any, error) {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	var c map[string]any
	if err := dec.Decode(&c); err != nil {
		return nil, fmt.Errorf("decode catalog: %w", err)
	}
	return c, nil
}

// LoadCatalog replaces the whole read model with the catalog in one transaction.
func LoadCatalog(ctx context.Context, pool *pgxpool.Pool, c map[string]any) (int, error) {
	if f := fmt.Sprint(c["format"]); f != "1" {
		return 0, fmt.Errorf("unsupported catalog format: %v", c["format"])
	}
	items, _ := c["products"].([]any)
	rows := make([]ProductRow, 0, len(items))
	for _, it := range items {
		m, ok := it.(map[string]any)
		if !ok {
			return 0, fmt.Errorf("catalog item is not an object")
		}
		r, err := BuildRow(m)
		if err != nil {
			return 0, err
		}
		rows = append(rows, r)
	}
	sections, err := Marshal(c["sections"])
	if err != nil {
		return 0, err
	}
	facets, err := Marshal(c["facets"])
	if err != nil {
		return 0, err
	}

	err = pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, "TRUNCATE products, variants, catalog_meta"); err != nil {
			return err
		}
		b := &pgx.Batch{}
		b.Queue("INSERT INTO catalog_meta (key, value) VALUES ($1, $2::jsonb)", "sections", string(sections))
		b.Queue("INSERT INTO catalog_meta (key, value) VALUES ($1, $2::jsonb)", "facets", string(facets))
		for _, r := range rows {
			doc, err := Marshal(r.Doc)
			if err != nil {
				return err
			}
			tile, err := Marshal(r.Tile)
			if err != nil {
				return err
			}
			fac, err := Marshal(r.Facets)
			if err != nil {
				return err
			}
			b.Queue(`INSERT INTO products (id, slug, name, brand, section_path, doc, tile, facets, price_min,
				price_per100g_min, in_stock, popularity, created_at, search_text, version)
				VALUES ($1, $2, $3, $4, $5, $6::jsonb, $7::jsonb, $8::jsonb, $9, $10, $11, $12, $13, $14, $15)`,
				r.ID, r.Slug, r.Name, r.Brand, r.SectionPath, string(doc), string(tile), string(fac), r.PriceMin,
				r.PricePer100gMin, r.InStock, r.Popularity, r.CreatedAt, r.SearchText, r.Version)
			for pos, v := range r.Variants {
				vdoc, err := Marshal(v)
				if err != nil {
					return err
				}
				var number, label *string
				if s, ok := v["swatch"].(map[string]any); ok {
					if n, ok := s["number"].(string); ok {
						number = &n
					}
					if l, ok := s["label"].(string); ok {
						label = &l
					}
				}
				var shopID *int64
				if n, ok := r.ShopIDs[str(v["id"])]; ok {
					shopID = &n
				}
				b.Queue(`INSERT INTO variants (id, product_id, position, color_number, color_label, doc, shop_product_id)
					VALUES ($1, $2, $3, $4, $5, $6::jsonb, $7)`, str(v["id"]), r.ID, pos, number, label, string(vdoc), shopID)
			}
		}
		return tx.SendBatch(ctx, b).Close()
	})
	if err != nil {
		return 0, fmt.Errorf("load catalog: %w", err)
	}
	return len(rows), nil
}
