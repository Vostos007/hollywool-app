// Package api serves mobile API v1 (catalog part) over the read model.
package api

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/Vostos007/hollywool-app/bff/internal/auth"
	"github.com/Vostos007/hollywool-app/bff/internal/cache"
	"github.com/Vostos007/hollywool-app/bff/internal/cart"
	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
	"github.com/Vostos007/hollywool-app/bff/internal/checkout"
	"github.com/Vostos007/hollywool-app/bff/internal/config"
	"github.com/Vostos007/hollywool-app/bff/internal/features"
)

var (
	platformRe = regexp.MustCompile(`^(ios|android)$`)
	versionRe  = regexp.MustCompile(`^\d+\.\d+\.\d+$`)
	sortRe     = regexp.MustCompile(`^(popular|new|price_asc|price_desc|price_per_100g_asc|name)$`)
)

const (
	searchLimit  = 500
	suggestLimit = 10
	maxVariants  = 200
)

type Server struct {
	cfg      config.Config
	pool     *pgxpool.Pool
	repo     *catalog.Repository
	carts    *cart.Store
	cache    *cache.Cache
	auth     *auth.Service     // nil: sign-in not configured
	checkout *checkout.Service // nil: checkout not configured
	flags    catalog.Obj       // remote feature flags for /v1/config, fixed at start
}

func New(cfg config.Config, pool *pgxpool.Pool, c *cache.Cache) *Server {
	flags, bad := features.Parse(cfg.Features)
	if len(bad) > 0 {
		slog.Warn("HW_FEATURES: entries ignored", "entries", bad)
	}
	obj := make(catalog.Obj, 0, len(flags))
	for _, f := range flags {
		obj = append(obj, catalog.KV{K: f.Name, V: f.On})
	}
	return &Server{cfg: cfg, pool: pool, repo: catalog.NewRepository(pool), carts: cart.NewStore(pool), cache: c, flags: obj}
}

// Carts is the cart store (the auth service merges guest carts into it).
func (s *Server) Carts() *cart.Store { return s.carts }

// WithCheckout turns on checkout and order history (needs sign-in too).
func (s *Server) WithCheckout(c *checkout.Service) *Server {
	s.checkout = c
	return s
}

// WithAuth turns on sign-in and customer carts.
func (s *Server) WithAuth(a *auth.Service) *Server {
	s.auth = a
	return s
}

// Handler returns the HTTP handler with all routes.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.healthz)
	mux.HandleFunc("GET /v1/config", s.config)
	mux.HandleFunc("GET /v1/home", s.home)
	mux.HandleFunc("GET /v1/catalog/sections", s.sections)
	mux.HandleFunc("GET /v1/catalog/products", s.listProducts)
	mux.HandleFunc("GET /v1/catalog/products/{productId}", s.product)
	mux.HandleFunc("GET /v1/catalog/variants", s.variants)
	mux.HandleFunc("GET /v1/search", s.search)
	mux.HandleFunc("GET /v1/search/suggest", s.suggest)
	mux.HandleFunc("GET /v1/cart", s.getCart)
	mux.HandleFunc("POST /v1/cart/items", s.addCartItems)
	mux.HandleFunc("PATCH /v1/cart/items/{variantId}", s.updateCartItem)
	mux.HandleFunc("DELETE /v1/cart/items/{variantId}", s.removeCartItem)
	mux.HandleFunc("POST /v1/auth/otp/request", s.requestOtp)
	mux.HandleFunc("POST /v1/auth/otp/verify", s.verifyOtp)
	mux.HandleFunc("POST /v1/auth/refresh", s.refreshTokens)
	mux.HandleFunc("POST /v1/auth/logout", s.logout)
	mux.HandleFunc("GET /v1/me", s.me)
	mux.HandleFunc("POST /v1/checkout/quote", s.quoteCheckout)
	mux.HandleFunc("POST /v1/orders", s.createOrder)
	mux.HandleFunc("GET /v1/orders", s.listOrders)
	mux.HandleFunc("GET /v1/orders/{orderId}", s.getOrder)
	mux.HandleFunc("/", func(w http.ResponseWriter, _ *http.Request) {
		writeProblem(w, http.StatusNotFound, "Not Found", "", "")
	})
	return gzipMiddleware(recoverMiddleware(s.withSession(mux)))
}

// ----------------------------------------------------------------- helpers

func writeJSON(w http.ResponseWriter, status int, body []byte) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_, _ = w.Write(body)
}

func writeProblem(w http.ResponseWriter, status int, title, detail, code string) {
	p := catalog.Obj{{K: "type", V: "about:blank"}, {K: "title", V: title}, {K: "status", V: status}}
	if detail != "" {
		p = append(p, catalog.KV{K: "detail", V: detail})
	}
	if code != "" {
		p = append(p, catalog.KV{K: "code", V: code})
	}
	b, _ := catalog.Marshal(p)
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(status)
	_, _ = w.Write(b)
}

func badRequest(w http.ResponseWriter, detail string) {
	writeProblem(w, http.StatusBadRequest, "Bad request", detail, "request.invalid")
}

// fail answers with 400 for client errors and 500 (logged) for the rest.
func fail(w http.ResponseWriter, r *http.Request, err error) {
	if catalog.IsBadRequest(err) {
		badRequest(w, err.Error())
		return
	}
	if errors.Is(err, context.Canceled) {
		return
	}
	slog.Error("request failed", "path", r.URL.Path, "err", err)
	writeProblem(w, http.StatusInternalServerError, "Internal Server Error", "", "")
}

// query parses the query string or answers 400.
func query(w http.ResponseWriter, r *http.Request) (*params, bool) {
	p, err := newParams(r.URL.RawQuery)
	if err != nil {
		badRequest(w, err.Error())
		return nil, false
	}
	return p, true
}

func marshal(v any) ([]byte, error) { return catalog.Marshal(v) }

// cacheKey is stable for the same set of query parameters, whatever their order.
func cacheKey(prefix string, q url.Values) string {
	pairs := []string{}
	for k, vs := range q {
		for _, v := range vs {
			pairs = append(pairs, url.QueryEscape(k)+"="+url.QueryEscape(v))
		}
	}
	sort.Strings(pairs)
	return prefix + ":" + strings.Join(pairs, "&")
}

// ----------------------------------------------------------------- service

func (s *Server) healthz(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if err := s.pool.Ping(ctx); err != nil {
		slog.Error("healthz: database", "err", err)
		writeProblem(w, http.StatusServiceUnavailable, "Database unavailable", "", "")
		return
	}
	b, _ := marshal(catalog.Obj{{K: "status", V: "ok"}, {K: "cache", V: s.cache.Ping(ctx)}})
	writeJSON(w, http.StatusOK, b)
}

func (s *Server) config(w http.ResponseWriter, r *http.Request) {
	p, ok := query(w, r)
	if !ok {
		return
	}
	p.str("platform", true, 0, 0, platformRe, "")
	p.str("appVersion", true, 0, 0, versionRe, "")
	if p.err != nil {
		badRequest(w, p.err.Error())
		return
	}
	b, _ := marshal(catalog.Obj{
		{K: "minSupportedVersion", V: s.cfg.MinSupportedVersion},
		{K: "latestVersion", V: s.cfg.LatestVersion},
		{K: "features", V: s.flags},
	})
	writeJSON(w, http.StatusOK, b)
}

// ----------------------------------------------------------------- catalog

func (s *Server) cached(w http.ResponseWriter, r *http.Request, key string, ttl time.Duration, produce func(ctx context.Context) (any, error)) {
	ctx := r.Context()
	body, err := s.cache.GetOrSet(ctx, key, ttl, func() ([]byte, error) {
		v, err := produce(ctx)
		if err != nil {
			return nil, err
		}
		return marshal(v)
	})
	if err != nil {
		fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, body)
}

func (s *Server) home(w http.ResponseWriter, r *http.Request) {
	s.cached(w, r, "home", s.cfg.CacheTTLList, func(ctx context.Context) (any, error) { return s.repo.Home(ctx) })
}

func (s *Server) sections(w http.ResponseWriter, r *http.Request) {
	s.cached(w, r, "sections", s.cfg.CacheTTLList, func(ctx context.Context) (any, error) {
		items, err := s.repo.Sections(ctx)
		if err != nil {
			return nil, err
		}
		return catalog.Obj{{K: "items", V: items}}, nil
	})
}

// listQuery parses the parameters shared by the catalog list and search.
func listQuery(p *params) (catalog.Query, error) {
	q := catalog.Query{
		Sort:  p.str("sort", false, 0, 0, sortRe, "popular"),
		Limit: p.intRange("limit", 1, 60, 24),
	}
	cursor := p.str("cursor", false, 0, 64, nil, "")
	if p.err != nil {
		return q, p.err
	}
	codes, raw := p.filters()
	f, err := catalog.ParseFilters(codes, raw)
	if err != nil {
		return q, err
	}
	q.Filters = f
	if q.Offset, err = catalog.DecodeCursor(cursor); err != nil {
		return q, err
	}
	return q, nil
}

func (s *Server) listProducts(w http.ResponseWriter, r *http.Request) {
	p, ok := query(w, r)
	if !ok {
		return
	}
	section := p.str("section", false, 0, 100, nil, "")
	inStock := p.boolean("inStock")
	q, err := listQuery(p)
	if err != nil {
		badRequest(w, err.Error())
		return
	}
	q.Section, q.InStock = section, inStock
	s.cached(w, r, cacheKey("list", p.q), s.cfg.CacheTTLList, func(ctx context.Context) (any, error) {
		return s.repo.ListProducts(ctx, q)
	})
}

func (s *Server) product(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("productId")
	if len([]rune(id)) > 200 {
		badRequest(w, "path.productId: string should have at most 200 characters")
		return
	}
	cached, err := s.cache.GetOrSet(r.Context(), "product:"+id, s.cfg.CacheTTLProduct, func() ([]byte, error) {
		doc, version, err := s.repo.Product(r.Context(), id)
		if err != nil || doc == nil {
			return nil, err
		}
		return append(append([]byte(version), '\n'), doc...), nil
	})
	if err != nil {
		fail(w, r, err)
		return
	}
	if cached == nil {
		writeProblem(w, http.StatusNotFound, "Product not found", "", "")
		return
	}
	version, body, _ := bytes.Cut(cached, []byte{'\n'})
	etag := `"` + string(version) + `"`
	w.Header().Set("ETag", etag)
	if r.Header.Get("If-None-Match") == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("Cache-Control", "public, max-age=30")
	writeJSON(w, http.StatusOK, body)
}

func (s *Server) variants(w http.ResponseWriter, r *http.Request) {
	p, ok := query(w, r)
	if !ok {
		return
	}
	ids := p.str("ids", true, 1, 8000, nil, "")
	if p.err != nil {
		badRequest(w, p.err.Error())
		return
	}
	list := []string{}
	for _, id := range strings.Split(ids, ",") {
		if id != "" && len(list) < maxVariants {
			list = append(list, id)
		}
	}
	items, err := s.repo.Variants(r.Context(), list)
	if err != nil {
		fail(w, r, err)
		return
	}
	b, err := marshal(catalog.Obj{{K: "items", V: items}})
	if err != nil {
		fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, b)
}

// ------------------------------------------------------------------ search

func (s *Server) search(w http.ResponseWriter, r *http.Request) {
	p, ok := query(w, r)
	if !ok {
		return
	}
	text := p.str("q", true, 1, 200, nil, "")
	q, err := listQuery(p)
	if err != nil {
		badRequest(w, err.Error())
		return
	}
	s.cached(w, r, cacheKey("search", p.q), s.cfg.CacheTTLList, func(ctx context.Context) (any, error) {
		ids, err := s.repo.SearchIDs(ctx, text, searchLimit)
		if err != nil {
			return nil, err
		}
		q.Search, q.SearchID = true, ids
		return s.repo.ListProducts(ctx, q)
	})
}

func (s *Server) suggest(w http.ResponseWriter, r *http.Request) {
	p, ok := query(w, r)
	if !ok {
		return
	}
	text := p.str("q", true, 1, 100, nil, "")
	if p.err != nil {
		badRequest(w, p.err.Error())
		return
	}
	items, err := s.repo.Suggest(r.Context(), text, suggestLimit)
	if err != nil {
		fail(w, r, err)
		return
	}
	b, err := marshal(catalog.Obj{{K: "items", V: items}})
	if err != nil {
		fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, b)
}
