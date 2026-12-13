package api_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/Vostos007/hollywool-app/bff/internal/contracttest"
)

type cartBody struct {
	ID    string `json:"id"`
	Lines []struct {
		Variant struct {
			ID string `json:"id"`
		} `json:"variant"`
		Quantity     int      `json:"quantity"`
		Services     []string `json:"services"`
		LineEstimate struct {
			AmountMinor int64 `json:"amountMinor"`
		} `json:"lineEstimate"`
		Problem *string `json:"problem"`
	} `json:"lines"`
	Estimate struct {
		AmountMinor int64 `json:"amountMinor"`
	} `json:"estimate"`
}

func send(t *testing.T, method, path, cartID, body string) resp {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	if cartID != "" {
		req.Header.Set("X-Cart-Id", cartID)
	}
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return resp{rec.Code, rec.Header(), rec.Body.Bytes()}
}

func cartOK(t *testing.T, r resp, contractPath, method string) cartBody {
	t.Helper()
	if r.status != http.StatusOK {
		t.Fatalf("status %d: %s", r.status, r.body)
	}
	if err := contracttest.ValidateResponse(contractPath, method, "200", r.body); err != nil {
		t.Fatalf("contract: %v\n%s", err, r.body)
	}
	var c cartBody
	if err := json.Unmarshal(r.body, &c); err != nil {
		t.Fatal(err)
	}
	if r.header.Get("X-Cart-Id") != c.ID || r.header.Get("Cache-Control") != "no-store" {
		t.Fatalf("headers %v", r.header)
	}
	return c
}

func TestCartGuestFlow(t *testing.T) {
	// Empty cart without an id: a fresh id, nothing stored yet.
	empty := cartOK(t, send(t, "GET", "/v1/cart", "", ""), "/v1/cart", "get")
	if empty.ID == "" || len(empty.Lines) != 0 {
		t.Fatalf("empty cart %+v", empty)
	}
	p := products[0]
	v1, v2 := p.Variants[0].ID, p.Variants[1].ID
	c := cartOK(t, send(t, "POST", "/v1/cart/items", "",
		`{"items":[{"variantId":"`+v1+`","quantity":2},{"variantId":"`+v2+`","quantity":1,"services":["hank_winding"]}]}`),
		"/v1/cart/items", "post")
	if len(c.Lines) != 2 || c.Lines[0].Variant.ID != v1 || c.Lines[0].Quantity != 2 {
		t.Fatalf("cart %+v", c)
	}
	id := c.ID
	// Adding the same color again sums quantities and keeps the order of lines.
	c = cartOK(t, send(t, "POST", "/v1/cart/items", id, `{"items":[{"variantId":"`+v1+`","quantity":3}]}`), "/v1/cart/items", "post")
	if c.ID != id || c.Lines[0].Quantity != 5 || c.Lines[1].Services[0] != "hank_winding" {
		t.Fatalf("after second add %+v", c)
	}
	var sum int64
	for _, l := range c.Lines {
		if l.Problem == nil {
			sum += l.LineEstimate.AmountMinor
		}
	}
	if c.Estimate.AmountMinor != sum || sum == 0 {
		t.Fatalf("estimate %d, lines %d", c.Estimate.AmountMinor, sum)
	}
	c = cartOK(t, send(t, "PATCH", "/v1/cart/items/"+v1, id, `{"quantity":1}`), "/v1/cart/items/{variantId}", "patch")
	if c.Lines[0].Quantity != 1 {
		t.Fatalf("patch %+v", c)
	}
	c = cartOK(t, send(t, "DELETE", "/v1/cart/items/"+v2, id, ""), "/v1/cart/items/{variantId}", "delete")
	if len(c.Lines) != 1 || c.ID != id {
		t.Fatalf("delete %+v", c)
	}
	c = cartOK(t, send(t, "GET", "/v1/cart", id, ""), "/v1/cart", "get")
	if len(c.Lines) != 1 {
		t.Fatalf("get %+v", c)
	}
}

func TestCartQuantityIsCapped(t *testing.T) {
	v := products[0].Variants[2].ID
	c := cartOK(t, send(t, "POST", "/v1/cart/items", "", `{"items":[{"variantId":"`+v+`","quantity":900}]}`), "/v1/cart/items", "post")
	c = cartOK(t, send(t, "POST", "/v1/cart/items", c.ID, `{"items":[{"variantId":"`+v+`","quantity":900}]}`), "/v1/cart/items", "post")
	if c.Lines[0].Quantity != 999 {
		t.Fatalf("quantity %d", c.Lines[0].Quantity)
	}
	// The demo catalog limits one order line (maxOrderQuantity), so the line is flagged.
	if c.Lines[0].Problem == nil || c.Estimate.AmountMinor != 0 {
		t.Fatalf("problem %v estimate %d", c.Lines[0].Problem, c.Estimate.AmountMinor)
	}
}

func TestCartErrors(t *testing.T) {
	v := products[0].Variants[0].ID
	for _, tc := range []struct {
		method, path, cartID, body string
		status                     int
		code                       string
	}{
		{"POST", "/v1/cart/items", "", `{"items":[]}`, 400, "request.invalid"},
		{"POST", "/v1/cart/items", "", `{"items":[{"variantId":"` + v + `","quantity":0}]}`, 400, "request.invalid"},
		{"POST", "/v1/cart/items", "", `{"items":[{"variantId":"` + v + `","quantity":1,"services":["gift_wrap"]}]}`, 400, "request.invalid"},
		{"POST", "/v1/cart/items", "", `{"items":[{"variantId":"v-nope","quantity":1}]}`, 404, "cart.variant_not_found"},
		{"POST", "/v1/cart/items", "", `not json`, 400, "request.invalid"},
		{"PATCH", "/v1/cart/items/" + v, "", `{"quantity":2}`, 404, "cart.not_found"},
		{"PATCH", "/v1/cart/items/" + v, "", `{}`, 400, "request.invalid"},
		{"POST", "/v1/cart/items", "", `{"items":[{"variantId":"` + v + `","quantity":1}]}` + strings.Repeat(" ", 70<<10), 413, "request.too_large"},
	} {
		r := send(t, tc.method, tc.path, tc.cartID, tc.body)
		var p struct {
			Code string `json:"code"`
		}
		_ = json.Unmarshal(r.body, &p)
		if r.status != tc.status || p.Code != tc.code {
			t.Errorf("%s %s %q: got %d %s", tc.method, tc.path, tc.body[:min(len(tc.body), 60)], r.status, r.body)
		}
	}
	// A foreign or forged id never reaches another cart: unknown ids start a new one.
	c := cartOK(t, send(t, "POST", "/v1/cart/items", "00000000-0000-4000-8000-000000000000",
		`{"items":[{"variantId":"`+v+`","quantity":1}]}`), "/v1/cart/items", "post")
	if c.ID == "00000000-0000-4000-8000-000000000000" {
		t.Fatal("client-chosen cart id was accepted")
	}
}
