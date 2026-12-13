package api_test

// Integration tests: real PostgreSQL and Valkey (CI service containers or a local stand), synthetic catalog.
// HW_DATABASE_URL / HW_VALKEY_URL as for the server; HW_TEST_CATALOG overrides the fixture path.

import (
	"compress/gzip"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/Vostos007/hollywool-app/bff/internal/api"
	"github.com/Vostos007/hollywool-app/bff/internal/cache"
	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
	"github.com/Vostos007/hollywool-app/bff/internal/config"
	"github.com/Vostos007/hollywool-app/bff/internal/contracttest"
	"github.com/Vostos007/hollywool-app/bff/internal/db"
)

var (
	handler  http.Handler
	testCfg  config.Config
	testPool *pgxpool.Pool
	testC    *cache.Cache
	fixture  struct {
		Products []struct {
			Product product        `json:"product"`
			Meta    map[string]any `json:"meta"`
		} `json:"products"`
	}
	products []product
)

type product struct {
	ID       string `json:"id"`
	Slug     string `json:"slug"`
	Name     string `json:"name"`
	Brand    string `json:"brand"`
	Variants []struct {
		ID     string `json:"id"`
		Swatch *struct {
			Number string `json:"number"`
			Label  string `json:"label"`
		} `json:"swatch"`
		Price struct {
			Per100g *struct {
				AmountMinor int64 `json:"amountMinor"`
			} `json:"per100g"`
		} `json:"price"`
	} `json:"variants"`
}

func catalogPath() string {
	if p := os.Getenv("HW_TEST_CATALOG"); p != "" {
		return p
	}
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..", "..", "mobile", "assets", "demo", "catalog.json")
}

func TestMain(m *testing.M) {
	os.Exit(run(m))
}

func run(m *testing.M) int {
	ctx := context.Background()
	cfg := config.FromEnv()
	raw, err := os.ReadFile(catalogPath())
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	if err := json.Unmarshal(raw, &fixture); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	for _, it := range fixture.Products {
		products = append(products, it.Product)
	}
	pool, err := db.Open(ctx, cfg.DatabaseURL, 10)
	if err != nil {
		fmt.Fprintln(os.Stderr, "database:", err)
		return 1
	}
	defer pool.Close()
	if err := db.EnsureSchema(ctx, pool); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	doc, err := catalog.DecodeCatalog(raw)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	if _, err := catalog.LoadCatalog(ctx, pool, doc); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	c := cache.New(cfg.ValkeyURL)
	defer c.Close()
	c.InvalidateAll(ctx)
	handler = api.New(cfg, pool, c).Handler()
	testCfg, testPool, testC = cfg, pool, c
	return m.Run()
}

type resp struct {
	status int
	header http.Header
	body   []byte
}

func get(t *testing.T, path string, params url.Values, headers ...string) resp {
	t.Helper()
	if params != nil {
		path += "?" + params.Encode()
	}
	req := httptest.NewRequest(http.MethodGet, path, nil)
	for i := 0; i+1 < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return resp{rec.Code, rec.Header(), rec.Body.Bytes()}
}

func ok(t *testing.T, r resp, contractPath string, out any) {
	t.Helper()
	if r.status != http.StatusOK {
		t.Fatalf("status %d: %s", r.status, r.body)
	}
	if contractPath != "" {
		if err := contracttest.ValidateResponse(contractPath, "get", "200", r.body); err != nil {
			t.Fatalf("contract %s: %v", contractPath, err)
		}
	}
	if out != nil {
		if err := json.Unmarshal(r.body, out); err != nil {
			t.Fatal(err)
		}
	}
}

func params(kv ...string) url.Values {
	v := url.Values{}
	for i := 0; i+1 < len(kv); i += 2 {
		v.Add(kv[i], kv[i+1])
	}
	return v
}

type tile struct {
	ID       string            `json:"id"`
	Name     string            `json:"name"`
	Brand    string            `json:"brand"`
	InStock  bool              `json:"inStock"`
	Swatches []json.RawMessage `json:"swatches"`
	Price    struct {
		Per100g *struct {
			AmountMinor int64 `json:"amountMinor"`
		} `json:"per100g"`
	} `json:"price"`
}

type page struct {
	Items  []tile `json:"items"`
	Facets []struct {
		Code   string `json:"code"`
		Values []struct {
			Value string `json:"value"`
			Count int    `json:"count"`
		} `json:"values"`
	} `json:"facets"`
	Total      int     `json:"total"`
	NextCursor *string `json:"nextCursor"`
}

func ids(p page) []string {
	out := []string{}
	for _, t := range p.Items {
		out = append(out, t.ID)
	}
	return out
}

// ------------------------------------------------------------------ catalog

func TestConfig(t *testing.T) {
	ok(t, get(t, "/v1/config", params("platform", "android", "appVersion", "0.1.0")), "/v1/config", nil)
}

func TestConfigRejectsBadPlatform(t *testing.T) {
	r := get(t, "/v1/config", params("platform", "windows", "appVersion", "0.1.0"))
	if r.status != http.StatusBadRequest || !strings.HasPrefix(r.header.Get("Content-Type"), "application/problem+json") {
		t.Fatalf("got %d %s", r.status, r.header.Get("Content-Type"))
	}
	if err := contracttest.ValidateResponse("/v1/config", "get", "default", r.body); err != nil {
		t.Fatal(err)
	}
}

func TestHome(t *testing.T) {
	var body struct {
		Blocks []struct {
			Kind string `json:"kind"`
		} `json:"blocks"`
	}
	ok(t, get(t, "/v1/home", nil), "/v1/home", &body)
	kinds := []string{}
	for _, b := range body.Blocks {
		kinds = append(kinds, b.Kind)
	}
	if !slices.Contains(kinds, "section_grid") || !slices.Contains(kinds, "product_rail") {
		t.Fatalf("kinds %v", kinds)
	}
}

func TestSections(t *testing.T) {
	var body struct {
		Items []struct {
			Slug string `json:"slug"`
		} `json:"items"`
	}
	ok(t, get(t, "/v1/catalog/sections", nil), "/v1/catalog/sections", &body)
	got := []string{}
	for _, s := range body.Items {
		got = append(got, s.Slug)
	}
	if !slices.Equal(got, []string{"pryazha", "instrumenty", "aksessuary"}) {
		t.Fatalf("sections %v", got)
	}
}

func TestListFirstPage(t *testing.T) {
	var body page
	ok(t, get(t, "/v1/catalog/products", params("limit", "10")), "/v1/catalog/products", &body)
	if len(body.Items) != 10 || body.Total != len(products) || body.NextCursor == nil {
		t.Fatalf("items %d total %d cursor %v", len(body.Items), body.Total, body.NextCursor)
	}
	codes := map[string]bool{}
	for _, f := range body.Facets {
		codes[f.Code] = true
	}
	for _, c := range []string{"brand", "colorFamily", "thickness"} {
		if !codes[c] {
			t.Fatalf("facet %s missing", c)
		}
	}
}

func TestPaginationWalksAllProducts(t *testing.T) {
	seen := []string{}
	cursor := ""
	for range 100 {
		p := params("limit", "60", "sort", "name")
		if cursor != "" {
			p.Set("cursor", cursor)
		}
		var body page
		ok(t, get(t, "/v1/catalog/products", p), "", &body)
		seen = append(seen, ids(body)...)
		if body.NextCursor == nil {
			break
		}
		cursor = *body.NextCursor
	}
	want := []string{}
	for _, p := range products {
		want = append(want, p.ID)
	}
	slices.Sort(seen)
	slices.Sort(want)
	if !slices.Equal(seen, want) {
		t.Fatalf("walked %d of %d products", len(seen), len(want))
	}
}

func TestSectionFilter(t *testing.T) {
	var yarn, tools page
	ok(t, get(t, "/v1/catalog/products", params("section", "pryazha", "limit", "60")), "", &yarn)
	if yarn.Total == 0 {
		t.Fatal("no yarn")
	}
	for _, it := range yarn.Items {
		if len(it.Swatches) == 0 {
			t.Fatalf("yarn tile %s without swatches", it.ID)
		}
	}
	ok(t, get(t, "/v1/catalog/products", params("section", "spitsy")), "", &tools)
	if tools.Total == 0 {
		t.Fatal("no needles")
	}
	for _, id := range ids(tools) {
		if slices.Contains(ids(yarn), id) {
			t.Fatalf("%s in both sections", id)
		}
	}
}

func TestFacetFilterAndCounts(t *testing.T) {
	brand := fixture.Products[0].Meta["facets"].(map[string]any)["brand"].([]any)[0].(string)
	expected := 0
	for _, it := range fixture.Products {
		if bs, ok := it.Meta["facets"].(map[string]any)["brand"].([]any); ok && slices.Contains(bs, any(brand)) {
			expected++
		}
	}
	var body page
	ok(t, get(t, "/v1/catalog/products", params("filter[brand]", brand, "limit", "60")), "/v1/catalog/products", &body)
	if body.Total != expected {
		t.Fatalf("total %d want %d", body.Total, expected)
	}
	for _, f := range body.Facets {
		if f.Code != "brand" {
			continue
		}
		// The facet ignores its own filter: other brands stay visible for multi-select.
		if len(f.Values) < 2 {
			t.Fatal("brand facet hides other brands")
		}
		for _, v := range f.Values {
			if v.Value == brand && v.Count != expected {
				t.Fatalf("count %d want %d", v.Count, expected)
			}
		}
		return
	}
	t.Fatal("no brand facet")
}

func TestInStockFilter(t *testing.T) {
	var body page
	ok(t, get(t, "/v1/catalog/products", params("inStock", "true", "limit", "60")), "", &body)
	for _, it := range body.Items {
		if !it.InStock {
			t.Fatalf("%s is out of stock", it.ID)
		}
	}
}

func TestSortPricePer100g(t *testing.T) {
	var body page
	ok(t, get(t, "/v1/catalog/products", params("section", "pryazha", "sort", "price_per_100g_asc", "limit", "60")), "", &body)
	prices := []int64{}
	for _, it := range body.Items {
		prices = append(prices, it.Price.Per100g.AmountMinor)
	}
	if !slices.IsSorted(prices) {
		t.Fatalf("not sorted: %v", prices)
	}
}

func TestBadCursorSortFilterLimit(t *testing.T) {
	for _, p := range []url.Values{
		params("cursor", "garbage!"), params("sort", "random"), params("filter[bad code]", "x"),
		params("limit", "0"), params("limit", "61"), params("inStock", "maybe"),
	} {
		r := get(t, "/v1/catalog/products", p)
		if r.status != http.StatusBadRequest {
			t.Fatalf("%v: status %d", p, r.status)
		}
		if err := contracttest.ValidateResponse("/v1/catalog/products", "get", "default", r.body); err != nil {
			t.Fatalf("%v: %v", p, err)
		}
	}
}

func TestProductCard(t *testing.T) {
	big := products[0]
	for _, p := range products {
		if len(p.Variants) > len(big.Variants) {
			big = p
		}
	}
	r := get(t, "/v1/catalog/products/"+big.ID, nil)
	var body struct {
		Variants []struct {
			Stock struct {
				Level string `json:"level"`
			} `json:"stock"`
			Price map[string]any `json:"price"`
		} `json:"variants"`
	}
	ok(t, r, "/v1/catalog/products/{productId}", &body)
	if len(body.Variants) != len(big.Variants) {
		t.Fatalf("variants %d want %d", len(body.Variants), len(big.Variants))
	}
	// Available colors come first in the palette; price per 100 g is present for yarn.
	out := false
	for _, v := range body.Variants {
		if v.Stock.Level == "out_of_stock" {
			out = true
		} else if out {
			t.Fatal("available color after an out-of-stock one")
		}
		if _, ok := v.Price["per100g"]; !ok {
			t.Fatal("no per100g")
		}
	}
	etag := r.header.Get("ETag")
	if etag == "" {
		t.Fatal("no ETag")
	}
	if r2 := get(t, "/v1/catalog/products/"+big.ID, nil, "If-None-Match", etag); r2.status != http.StatusNotModified {
		t.Fatalf("If-None-Match: %d", r2.status)
	}
}

func TestProductBySlugAnd404(t *testing.T) {
	var body struct {
		ID string `json:"id"`
	}
	ok(t, get(t, "/v1/catalog/products/"+products[0].Slug, nil), "", &body)
	if body.ID != products[0].ID {
		t.Fatalf("slug lookup gave %s", body.ID)
	}
	r := get(t, "/v1/catalog/products/p-nope", nil)
	if r.status != http.StatusNotFound {
		t.Fatalf("status %d", r.status)
	}
	if err := contracttest.ValidateResponse("/v1/catalog/products/{productId}", "get", "404", r.body); err != nil {
		t.Fatal(err)
	}
}

func TestVariantsBatch(t *testing.T) {
	want := []string{products[0].Variants[0].ID, "v-missing", products[1].Variants[0].ID}
	var body struct {
		Items []struct {
			ID string `json:"id"`
		} `json:"items"`
	}
	ok(t, get(t, "/v1/catalog/variants", params("ids", strings.Join(want, ","))), "/v1/catalog/variants", &body)
	got := []string{}
	for _, v := range body.Items {
		got = append(got, v.ID)
	}
	if !slices.Equal(got, []string{want[0], want[2]}) {
		t.Fatalf("got %v", got)
	}
}

func TestUnknownRouteIsProblem(t *testing.T) {
	r := get(t, "/v1/nope", nil)
	if r.status != http.StatusNotFound || r.header.Get("Content-Type") != "application/problem+json" {
		t.Fatalf("%d %s", r.status, r.header.Get("Content-Type"))
	}
}

func TestGzip(t *testing.T) {
	r := get(t, "/v1/catalog/products", params("limit", "60"), "Accept-Encoding", "gzip")
	if r.header.Get("Content-Encoding") != "gzip" {
		t.Fatal("large list not compressed")
	}
	zr, err := gzip.NewReader(strings.NewReader(string(r.body)))
	if err != nil {
		t.Fatal(err)
	}
	plain, err := io.ReadAll(zr)
	if err != nil {
		t.Fatal(err)
	}
	ok(t, resp{http.StatusOK, r.header, plain}, "/v1/catalog/products", nil)
	small := get(t, "/v1/config", params("platform", "ios", "appVersion", "1.0.0"), "Accept-Encoding", "gzip")
	if small.header.Get("Content-Encoding") != "" {
		t.Fatal("small response compressed")
	}
}

func TestHealthz(t *testing.T) {
	var body struct {
		Status string `json:"status"`
	}
	ok(t, get(t, "/healthz", nil), "", &body)
	if body.Status != "ok" {
		t.Fatal(body.Status)
	}
}

// ------------------------------------------------------------------ fixture

func TestFixtureMatchesContract(t *testing.T) {
	var raw struct {
		Products []struct {
			Product json.RawMessage `json:"product"`
		} `json:"products"`
	}
	data, err := os.ReadFile(catalogPath())
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatal(err)
	}
	for _, it := range raw.Products {
		if err := contracttest.ValidateSchema("Product", it.Product); err != nil {
			t.Fatal(err)
		}
	}
}

func TestFixturePalettes(t *testing.T) {
	biggest := 0
	for _, it := range fixture.Products {
		if it.Meta["kind"] != "yarn" {
			continue
		}
		p := it.Product
		biggest = max(biggest, len(p.Variants))
		numbers, labels := map[string]bool{}, map[string]bool{}
		for _, v := range p.Variants {
			if numbers[v.Swatch.Number] || labels[v.Swatch.Label] {
				t.Fatalf("%s: duplicate color %s", p.Name, v.Swatch.Number)
			}
			numbers[v.Swatch.Number], labels[v.Swatch.Label] = true, true
			if v.Price.Per100g == nil || v.Price.Per100g.AmountMinor <= 0 {
				t.Fatalf("%s: no price per 100 g", p.Name)
			}
		}
	}
	if biggest > 100 || biggest < 60 {
		t.Fatalf("biggest palette %d, want 60..100", biggest)
	}
}

func TestFixtureIDsUnique(t *testing.T) {
	seen := map[string]bool{}
	for _, p := range products {
		for _, k := range append([]string{"p:" + p.ID, "s:" + p.Slug}, func() []string {
			out := []string{}
			for _, v := range p.Variants {
				out = append(out, "v:"+v.ID)
			}
			return out
		}()...) {
			if seen[k] {
				t.Fatalf("duplicate %s", k)
			}
			seen[k] = true
		}
	}
}

func TestContractValidatorRejectsWrongShape(t *testing.T) {
	if err := contracttest.ValidateResponse("/v1/config", "get", "200", []byte(`{"latestVersion":1}`)); err == nil {
		t.Fatal("validator accepted a body that breaks the contract")
	}
}

func TestGzipRespectsQZero(t *testing.T) {
	for _, h := range []string{"identity, gzip;q=0", "gzip; q=0.0", "*;q=0", "br"} {
		r := get(t, "/v1/catalog/products", params("limit", "60"), "Accept-Encoding", h)
		if r.header.Get("Content-Encoding") != "" {
			t.Fatalf("%q: compressed anyway", h)
		}
	}
	for _, h := range []string{"gzip;q=0.5", "*", "br, GZIP"} {
		r := get(t, "/v1/catalog/products", params("limit", "60"), "Accept-Encoding", h)
		if r.header.Get("Content-Encoding") != "gzip" {
			t.Fatalf("%q: not compressed", h)
		}
	}
}
