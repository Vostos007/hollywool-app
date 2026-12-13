package api

import (
	"log/slog"
	"net/http"

	"github.com/Vostos007/hollywool-app/bff/internal/bitrix"
	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
	"github.com/Vostos007/hollywool-app/bff/internal/checkout"
)

// Checkout and order history: signed-in customers only; prices and rules come from the shop engine.

func (s *Server) checkoutReady(w http.ResponseWriter, r *http.Request) (checkout.Customer, bool) {
	if s.checkout == nil || s.auth == nil {
		writeProblem(w, http.StatusServiceUnavailable, "Service Unavailable", "checkout is not configured", "checkout.unavailable")
		return checkout.Customer{}, false
	}
	c, ok := requireCustomer(w, r)
	if !ok {
		return checkout.Customer{}, false
	}
	shopID, err := s.auth.ShopUserID(r.Context(), c.Subject)
	if err != nil {
		fail(w, r, err)
		return checkout.Customer{}, false
	}
	return checkout.Customer{ID: c.Subject, ShopUserID: shopID}, true
}

func (s *Server) checkoutFail(w http.ResponseWriter, r *http.Request, err error) {
	e, ok := checkout.AsError(err)
	if !ok {
		if be, ok := bitrix.AsError(err); ok {
			// the shop module refused for a reason the app cannot fix (signature, policy missing...)
			slog.Error("shop module error", "path", r.URL.Path, "err", be)
			writeProblem(w, http.StatusBadGateway, "Bad Gateway", "the shop did not answer, try again", "checkout.shop_unavailable")
			return
		}
		fail(w, r, err)
		return
	}
	p := catalog.Obj{{K: "type", V: "about:blank"}, {K: "title", V: http.StatusText(e.Status)}, {K: "status", V: e.Status},
		{K: "detail", V: e.Msg}, {K: "code", V: e.Code}}
	switch d := e.Details.(type) {
	case []bitrix.Problem:
		items := make([]catalog.Obj, 0, len(d))
		for _, pr := range d {
			items = append(items, catalog.Obj{{K: "code", V: pr.Code}, {K: "message", V: pr.Message}})
		}
		p = append(p, catalog.KV{K: "problems", V: items})
	case map[string]any:
		if ids, ok := d["variantIds"].([]string); ok {
			p = append(p, catalog.KV{K: "unavailableVariantIds", V: ids})
		}
	}
	b, err := marshal(p)
	if err != nil {
		fail(w, r, err)
		return
	}
	w.Header().Set("Content-Type", "application/problem+json")
	w.WriteHeader(e.Status)
	_, _ = w.Write(b)
}

func (s *Server) quoteCheckout(w http.ResponseWriter, r *http.Request) {
	c, ok := s.checkoutReady(w, r)
	if !ok {
		return
	}
	var in checkout.QuoteRequest
	if !readJSON(w, r, &in) {
		return
	}
	q, err := s.checkout.Quote(r.Context(), c, in)
	if err != nil {
		s.checkoutFail(w, r, err)
		return
	}
	noStoreJSON(w, r, http.StatusOK, q)
}

func (s *Server) createOrder(w http.ResponseWriter, r *http.Request) {
	c, ok := s.checkoutReady(w, r)
	if !ok {
		return
	}
	var in checkout.CreateOrderRequest
	if !readJSON(w, r, &in) {
		return
	}
	o, err := s.checkout.CreateOrder(r.Context(), c, r.Header.Get("Idempotency-Key"), in)
	if err != nil {
		s.checkoutFail(w, r, err)
		return
	}
	noStoreJSON(w, r, http.StatusCreated, o)
}

func (s *Server) listOrders(w http.ResponseWriter, r *http.Request) {
	c, ok := s.checkoutReady(w, r)
	if !ok {
		return
	}
	p, ok := query(w, r)
	if !ok {
		return
	}
	cursor := p.str("cursor", false, 1, 20, nil, "")
	limit := p.intRange("limit", 1, 60, 20)
	if p.err != nil {
		badRequest(w, p.err.Error())
		return
	}
	page, err := s.checkout.Orders(r.Context(), c, cursor, limit)
	if err != nil {
		s.checkoutFail(w, r, err)
		return
	}
	noStoreJSON(w, r, http.StatusOK, page)
}

func (s *Server) getOrder(w http.ResponseWriter, r *http.Request) {
	c, ok := s.checkoutReady(w, r)
	if !ok {
		return
	}
	o, err := s.checkout.Order(r.Context(), c, r.PathValue("orderId"))
	if err != nil {
		s.checkoutFail(w, r, err)
		return
	}
	noStoreJSON(w, r, http.StatusOK, o)
}
