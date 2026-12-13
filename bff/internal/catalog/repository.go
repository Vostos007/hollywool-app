package catalog

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Catalog queries over the PostgreSQL read model. Never calls the shop engine.

var sorts = map[string]string{
	"popular":            "p.popularity DESC, p.id",
	"new":                "p.created_at DESC, p.id",
	"price_asc":          "p.price_min ASC, p.id",
	"price_desc":         "p.price_min DESC, p.id",
	"price_per_100g_asc": "p.price_per100g_min ASC NULLS LAST, p.price_min ASC, p.id",
	"name":               "p.name ASC, p.id",
}

// ValidSort reports whether the sort key is known.
func ValidSort(s string) bool { _, ok := sorts[s]; return ok }

var facetCodeRe = regexp.MustCompile(`^[A-Za-z][A-Za-z0-9_]{0,31}$`)

const (
	maxFilterValues = 50
	maxOffset       = 100_000
)

// BadRequestError is a client error with a message safe to show.
type BadRequestError struct{ Msg string }

func (e *BadRequestError) Error() string { return e.Msg }

func badRequest(format string, a ...any) error { return &BadRequestError{fmt.Sprintf(format, a...)} }

// IsBadRequest reports whether err is a BadRequestError.
func IsBadRequest(err error) bool {
	var b *BadRequestError
	return errors.As(err, &b)
}

func EncodeCursor(offset int) string {
	return base64.RawURLEncoding.EncodeToString([]byte("o:" + strconv.Itoa(offset)))
}

func DecodeCursor(cursor string) (int, error) {
	if cursor == "" {
		return 0, nil
	}
	raw, err := base64.RawURLEncoding.DecodeString(strings.TrimRight(cursor, "="))
	if err != nil || !strings.HasPrefix(string(raw), "o:") {
		return 0, badRequest("invalid cursor")
	}
	n, err := strconv.Atoi(string(raw[2:]))
	if err != nil || n < 0 || n > maxOffset {
		return 0, badRequest("invalid cursor")
	}
	return n, nil
}

// Filter is one facet filter; order follows the request so SQL and cache keys are stable.
type Filter struct {
	Code   string
	Values []string
}

// ParseFilters turns filter[brand]=a,b into filters. Input keeps first-seen order of codes.
func ParseFilters(codes []string, raw map[string]string) ([]Filter, error) {
	out := []Filter{}
	for _, code := range codes {
		if !facetCodeRe.MatchString(code) {
			return nil, badRequest("invalid filter name: %s", code)
		}
		values := []string{}
		for _, v := range strings.Split(raw[code], ",") {
			if v = strings.TrimSpace(v); v != "" {
				values = append(values, v)
			}
		}
		if len(values) > maxFilterValues {
			return nil, badRequest("too many values for filter %s", code)
		}
		if len(values) > 0 {
			out = append(out, Filter{code, values})
		}
	}
	return out, nil
}

type Query struct {
	Section  string
	Filters  []Filter
	InStock  bool
	Sort     string
	Offset   int
	Limit    int
	SearchID []string // nil: no search; otherwise ranked product ids
	Search   bool
}

type where struct {
	parts []string
	args  []any
}

// add appends a condition; each "{}" in sql becomes the next $n placeholder ("?" is a jsonb operator).
func (w *where) add(sql string, args ...any) {
	for _, a := range args {
		w.args = append(w.args, a)
		sql = strings.Replace(sql, "{}", "$"+strconv.Itoa(len(w.args)), 1)
	}
	w.parts = append(w.parts, sql)
}

func (w *where) arg(a any) string {
	w.args = append(w.args, a)
	return "$" + strconv.Itoa(len(w.args))
}

func (w *where) sql() string {
	if len(w.parts) == 0 {
		return "TRUE"
	}
	return strings.Join(w.parts, " AND ")
}

func baseWhere(q Query, skipFacet string) *where {
	w := &where{}
	if q.Section != "" {
		w.add("p.section_path @> ARRAY[{}]::text[]", q.Section)
	}
	if q.InStock {
		w.add("p.in_stock")
	}
	if q.Search {
		w.add("p.id = ANY({}::text[])", nonNil(q.SearchID))
	}
	for _, f := range q.Filters {
		if f.Code == skipFacet {
			continue
		}
		w.add("(p.facets -> {}::text) ?| {}::text[]", f.Code, f.Values)
	}
	return w
}

func nonNil(s []string) []string {
	if s == nil {
		return []string{}
	}
	return s
}

type Repository struct{ pool *pgxpool.Pool }

func NewRepository(pool *pgxpool.Pool) *Repository { return &Repository{pool: pool} }

func (r *Repository) meta(ctx context.Context, key string) ([]byte, error) {
	var v []byte
	err := r.pool.QueryRow(ctx, "SELECT value FROM catalog_meta WHERE key = $1", key).Scan(&v)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	return v, err
}

// Sections returns the section tree as stored (JSON array).
func (r *Repository) Sections(ctx context.Context) (json.RawMessage, error) {
	v, err := r.meta(ctx, "sections")
	if err != nil {
		return nil, err
	}
	if v == nil {
		return json.RawMessage("[]"), nil
	}
	return CompactRaw(v), nil
}

// Product returns the product card and its version, looked up by id or slug.
func (r *Repository) Product(ctx context.Context, idOrSlug string) (json.RawMessage, string, error) {
	var doc []byte
	var version string
	err := r.pool.QueryRow(ctx, "SELECT doc, version FROM products WHERE id = $1 OR slug = $1 LIMIT 1", idOrSlug).
		Scan(&doc, &version)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", nil
	}
	if err != nil {
		return nil, "", err
	}
	return CompactRaw(doc), version, nil
}

// Variants returns variant documents in the order of ids, skipping unknown ones.
func (r *Repository) Variants(ctx context.Context, ids []string) ([]json.RawMessage, error) {
	rows, err := r.pool.Query(ctx, "SELECT id, doc FROM variants WHERE id = ANY($1::text[])", nonNil(ids))
	if err != nil {
		return nil, err
	}
	byID := map[string]json.RawMessage{}
	var id string
	var doc []byte
	_, err = pgx.ForEachRow(rows, []any{&id, &doc}, func() error {
		byID[id] = CompactRaw(doc)
		return nil
	})
	if err != nil {
		return nil, err
	}
	out := []json.RawMessage{}
	for _, i := range ids {
		if d, ok := byID[i]; ok {
			out = append(out, d)
		}
	}
	return out, nil
}

// ListProducts returns one page of tiles with facet counts.
func (r *Repository) ListProducts(ctx context.Context, q Query) (Obj, error) {
	order, ok := sorts[q.Sort]
	if !ok {
		return nil, badRequest("unknown sort: %s", q.Sort)
	}
	w := baseWhere(q, "")
	if q.Search && q.Sort == "popular" {
		// For search, "popular" means relevance first (order of ids), then popularity.
		order = "array_position(" + w.arg(nonNil(q.SearchID)) + "::text[], p.id), p.popularity DESC"
	}
	lim, off := w.arg(q.Limit), w.arg(q.Offset)
	rows, err := r.pool.Query(ctx, "SELECT p.tile, count(*) OVER () FROM products p WHERE "+w.sql()+
		" ORDER BY "+order+" LIMIT "+lim+" OFFSET "+off, w.args...)
	if err != nil {
		return nil, err
	}
	items := []json.RawMessage{}
	var total int64
	var tile []byte
	_, err = pgx.ForEachRow(rows, []any{&tile, &total}, func() error {
		items = append(items, CompactRaw(tile))
		return nil
	})
	if err != nil {
		return nil, err
	}
	if len(items) == 0 {
		cw := baseWhere(q, "")
		if err := r.pool.QueryRow(ctx, "SELECT count(*) FROM products p WHERE "+cw.sql(), cw.args...).Scan(&total); err != nil {
			return nil, err
		}
	}
	facets, err := r.facets(ctx, q)
	if err != nil {
		return nil, err
	}
	next := q.Offset + len(items)
	var cursor any
	if int64(next) < total {
		cursor = EncodeCursor(next)
	}
	return Obj{{"items", items}, {"facets", facets}, {"total", total}, {"nextCursor", cursor}}, nil
}

type facetDef struct {
	Code   string `json:"code"`
	Name   string `json:"name"`
	Kind   string `json:"kind"`
	Values []struct {
		Value string  `json:"value"`
		Label string  `json:"label"`
		Hex   *string `json:"hex"`
	} `json:"values"`
}

// facets counts products per facet value. Each facet ignores its own filter, so selected values stay visible.
func (r *Repository) facets(ctx context.Context, q Query) ([]Obj, error) {
	raw, err := r.meta(ctx, "facets")
	if err != nil {
		return nil, err
	}
	var defs []facetDef
	if raw != nil {
		if err := json.Unmarshal(raw, &defs); err != nil {
			return nil, fmt.Errorf("facet definitions: %w", err)
		}
	}
	// All facets in one round trip.
	batch := &pgx.Batch{}
	for _, d := range defs {
		w := baseWhere(q, d.Code)
		code := w.arg(d.Code)
		batch.Queue("SELECT v, count(*) FROM products p, jsonb_array_elements_text(p.facets -> "+code+
			"::text) v WHERE "+w.sql()+" GROUP BY v", w.args...)
	}
	br := r.pool.SendBatch(ctx, batch)
	defer func() { _ = br.Close() }()
	out := []Obj{}
	for _, d := range defs {
		rows, err := br.Query()
		if err != nil {
			return nil, err
		}
		counts := map[string]int64{}
		var v string
		var n int64
		if _, err := pgx.ForEachRow(rows, []any{&v, &n}, func() error { counts[v] = n; return nil }); err != nil {
			return nil, err
		}
		values := []Obj{}
		for _, fv := range d.Values {
			if c := counts[fv.Value]; c > 0 {
				item := Obj{{"value", fv.Value}, {"label", fv.Label}, {"count", c}}
				if fv.Hex != nil {
					item = append(item, KV{"hex", *fv.Hex})
				}
				values = append(values, item)
			}
		}
		if len(values) > 0 {
			out = append(out, Obj{{"code", d.Code}, {"name", d.Name}, {"kind", d.Kind}, {"values", values}})
		}
	}
	return out, nil
}

func isDigits(s string) bool {
	for _, c := range s {
		if c < '0' || c > '9' {
			return false
		}
	}
	return s != ""
}

type ranker struct {
	order []string
	score map[string]float64
}

func (k *ranker) put(id string, s float64) {
	old, ok := k.score[id]
	if !ok {
		k.order = append(k.order, id)
		k.score[id] = s
	} else if s > old {
		k.score[id] = s
	}
}

func (k *ranker) collect(rows pgx.Rows, fixed float64, withScore bool) error {
	var id string
	var s float64
	dest := []any{&id}
	if withScore {
		dest = append(dest, &s)
	}
	_, err := pgx.ForEachRow(rows, dest, func() error {
		if withScore {
			k.put(id, fixed+s)
		} else {
			k.put(id, fixed)
		}
		return nil
	})
	return err
}

// SearchIDs returns product ids ranked by relevance (PostgreSQL fallback for the shop's OpenSearch).
// Matches all words in name/brand/properties (also with the keyboard layout fixed), color number or
// name of any variant, and trigram similarity for typos.
func (r *Repository) SearchIDs(ctx context.Context, text string, limit int) ([]string, error) {
	queries := []string{Normalize(text)}
	if s := LayoutSwap(text); s != "" {
		queries = append(queries, s)
	}
	k := &ranker{score: map[string]float64{}}
	for _, qtext := range queries {
		toks := Tokens(qtext)
		if len(toks) == 0 {
			continue
		}
		numbers, stripped, words := []string{}, []string{}, []string{}
		for _, t := range toks {
			if isDigits(t) {
				numbers = append(numbers, t)
				n := strings.TrimLeft(t, "0")
				if n == "" {
					n = "0"
				}
				stripped = append(stripped, n)
			} else {
				words = append(words, t)
			}
		}
		// 1. Color number, optionally with product words: "облако 12", "12".
		if len(numbers) > 0 {
			rows, err := r.pool.Query(ctx, `
				SELECT DISTINCT v.product_id
				FROM variants v JOIN products p ON p.id = v.product_id
				WHERE (v.color_number = ANY($1::text[]) OR ltrim(v.color_number, '0') = ANY($2::text[]))
				  AND (cardinality($3::text[]) = 0
				       OR (SELECT bool_and(p.search_text LIKE '%' || w || '%'
				                           OR lower(v.color_label) LIKE '%' || w || '%')
				           FROM unnest($3::text[]) w))
				LIMIT $4`, numbers, stripped, words, limit)
			if err != nil {
				return nil, err
			}
			if err := k.collect(rows, 3.0, false); err != nil {
				return nil, err
			}
		}
		if len(words) == 0 {
			continue
		}
		joined := strings.Join(words, " ")
		// 2. All words present in product text.
		rows, err := r.pool.Query(ctx, `
			SELECT p.id, similarity(p.search_text, $2)::float8 AS s FROM products p
			WHERE (SELECT bool_and(p.search_text LIKE '%' || w || '%') FROM unnest($1::text[]) w)
			ORDER BY s DESC LIMIT $3`, words, joined, limit)
		if err != nil {
			return nil, err
		}
		if err := k.collect(rows, 2.0, true); err != nil {
			return nil, err
		}
		// 3. Color name ("пшеничный").
		rows, err = r.pool.Query(ctx, `
			SELECT DISTINCT v.product_id FROM variants v
			WHERE (SELECT bool_and(lower(v.color_label) LIKE '%' || w || '%') FROM unnest($1::text[]) w)
			LIMIT $2`, words, limit)
		if err != nil {
			return nil, err
		}
		if err := k.collect(rows, 1.5, false); err != nil {
			return nil, err
		}
		// 4. Typos: word similarity on product text.
		if len(k.order) < 5 {
			rows, err := r.pool.Query(ctx, `
				SELECT p.id, word_similarity($1, p.search_text)::float8 AS s FROM products p
				WHERE $1 <% p.search_text ORDER BY s DESC LIMIT $2`, joined, limit)
			if err != nil {
				return nil, err
			}
			if err := k.collect(rows, 0, true); err != nil {
				return nil, err
			}
		}
	}
	ids := append([]string{}, k.order...)
	sort.SliceStable(ids, func(i, j int) bool { return k.score[ids[i]] > k.score[ids[j]] })
	if len(ids) > limit {
		ids = ids[:limit]
	}
	return ids, nil
}

// Suggest returns search suggestions: brands, products and colors.
func (r *Repository) Suggest(ctx context.Context, text string, limit int) ([]Obj, error) {
	q := Normalize(text)
	if q == "" {
		return []Obj{}, nil
	}
	patterns := []string{q}
	if s := LayoutSwap(text); s != "" {
		patterns = append(patterns, s)
	}
	out := []Obj{}
	for _, pat := range patterns {
		like := strings.NewReplacer(`\`, "", "%", "", "_", "").Replace(pat) + "%"
		rows, err := r.pool.Query(ctx, "SELECT DISTINCT brand FROM products WHERE lower(brand) LIKE $1 OR lower(brand) LIKE $2 "+
			"ORDER BY brand LIMIT 3", like, "% "+like)
		if err != nil {
			return nil, err
		}
		var brand string
		if _, err := pgx.ForEachRow(rows, []any{&brand}, func() error {
			out = append(out, Obj{{"kind", "brand"}, {"label", brand}, {"deeplink", "hollywool://search?q=" + brand}})
			return nil
		}); err != nil {
			return nil, err
		}
		rows, err = r.pool.Query(ctx, "SELECT id, name FROM products WHERE search_text LIKE $1 ORDER BY popularity DESC LIMIT $2",
			"%"+like, limit)
		if err != nil {
			return nil, err
		}
		var id, name string
		if _, err := pgx.ForEachRow(rows, []any{&id, &name}, func() error {
			out = append(out, Obj{{"kind", "product"}, {"label", name}, {"deeplink", "hollywool://product/" + id}})
			return nil
		}); err != nil {
			return nil, err
		}
		rows, err = r.pool.Query(ctx, `
			SELECT v.id, v.product_id, coalesce(v.color_label, ''), p.name FROM variants v
			JOIN products p ON p.id = v.product_id
			WHERE v.color_number = $1 OR lower(v.color_label) LIKE $2
			ORDER BY p.popularity DESC LIMIT 5`, pat, "%"+like)
		if err != nil {
			return nil, err
		}
		var vid, pid, label string
		if _, err := pgx.ForEachRow(rows, []any{&vid, &pid, &label, &name}, func() error {
			out = append(out, Obj{{"kind", "color"}, {"label", name + ", " + label},
				{"deeplink", "hollywool://product/" + pid + "?variant=" + vid}})
			return nil
		}); err != nil {
			return nil, err
		}
		if len(out) > 0 {
			break
		}
	}
	seen := map[string]bool{}
	unique := []Obj{}
	for _, s := range out {
		key := s[0].V.(string) + "\x00" + s[1].V.(string)
		if !seen[key] {
			seen[key] = true
			unique = append(unique, s)
		}
	}
	if len(unique) > 20 {
		unique = unique[:20]
	}
	return unique, nil
}

func (r *Repository) tiles(ctx context.Context, sql string) ([]json.RawMessage, error) {
	rows, err := r.pool.Query(ctx, sql)
	if err != nil {
		return nil, err
	}
	out := []json.RawMessage{}
	var tile []byte
	_, err = pgx.ForEachRow(rows, []any{&tile}, func() error {
		out = append(out, CompactRaw(tile))
		return nil
	})
	return out, err
}

// Home returns the blocks of the home screen.
func (r *Repository) Home(ctx context.Context) (Obj, error) {
	newest, err := r.tiles(ctx, "SELECT tile FROM products ORDER BY created_at DESC LIMIT 12")
	if err != nil {
		return nil, err
	}
	sale, err := r.tiles(ctx, "SELECT tile FROM products WHERE tile->'badges' ? 'sale' AND in_stock ORDER BY popularity DESC LIMIT 12")
	if err != nil {
		return nil, err
	}
	popular, err := r.tiles(ctx, "SELECT tile FROM products WHERE in_stock ORDER BY popularity DESC LIMIT 12")
	if err != nil {
		return nil, err
	}
	rows, err := r.pool.Query(ctx, "SELECT brand, count(*) FROM products GROUP BY brand ORDER BY count(*) DESC, brand LIMIT 12")
	if err != nil {
		return nil, err
	}
	brands := []Obj{}
	var brand string
	var n int64
	if _, err := pgx.ForEachRow(rows, []any{&brand, &n}, func() error {
		brands = append(brands, Obj{{"name", brand}, {"productCount", n}})
		return nil
	}); err != nil {
		return nil, err
	}
	rawSections, err := r.meta(ctx, "sections")
	if err != nil {
		return nil, err
	}
	var sections []struct {
		Slug         string      `json:"slug"`
		Name         string      `json:"name"`
		ProductCount json.Number `json:"productCount"`
	}
	if rawSections != nil {
		if err := json.Unmarshal(rawSections, &sections); err != nil {
			return nil, fmt.Errorf("sections: %w", err)
		}
	}
	sectionItems := []Obj{}
	for _, s := range sections {
		count := s.ProductCount
		if count == "" {
			count = "0"
		}
		sectionItems = append(sectionItems, Obj{{"slug", s.Slug}, {"name", s.Name}, {"productCount", count}})
	}
	blocks := []Obj{
		{{"id", "sections"}, {"kind", "section_grid"}, {"title", "Каталог"}, {"items", sectionItems}},
		{{"id", "new"}, {"kind", "product_rail"}, {"title", "Новинки"}, {"deeplink", "hollywool://catalog?sort=new"},
			{"items", newest}},
		{{"id", "popular"}, {"kind", "product_rail"}, {"title", "Популярное"}, {"items", popular}},
	}
	if len(sale) > 0 {
		blocks = append(blocks, Obj{{"id", "sale"}, {"kind", "product_rail"}, {"title", "Скидки"}, {"items", sale}})
	}
	blocks = append(blocks, Obj{{"id", "brands"}, {"kind", "brand_rail"}, {"title", "Бренды"}, {"items", brands}})
	return Obj{{"blocks", blocks}}, nil
}
