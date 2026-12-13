package api_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/Vostos007/hollywool-app/bff/internal/api"
	"github.com/Vostos007/hollywool-app/bff/internal/auth"
	"github.com/Vostos007/hollywool-app/bff/internal/bitrix"
	"github.com/Vostos007/hollywool-app/bff/internal/contracttest"
)

// fakeShop stands in for the shop module: remembers mailed codes, resolves accounts.
type fakeShop struct {
	mu      sync.Mutex
	codes   map[string]string
	failErr error
	blocked map[string]bool
	known   map[string]bool
}

func (f *fakeShop) SendLoginCode(_ context.Context, email, code string, _ time.Duration) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.failErr != nil {
		return f.failErr
	}
	f.codes[email] = code
	return nil
}

func (f *fakeShop) ResolveUser(_ context.Context, email string) (bitrix.ResolvedUser, error) {
	if f.blocked[email] {
		return bitrix.ResolvedUser{}, &bitrix.Error{HTTPStatus: 403, Code: "HW_STAFF_ACCOUNT", Message: "staff"}
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	created := !f.known[email]
	f.known[email] = true
	return bitrix.ResolvedUser{UserID: 100 + len(email), Created: created}, nil
}

func (f *fakeShop) code(email string) string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.codes[email]
}

var (
	authOnce    sync.Once
	authHandler http.Handler
	shop        = &fakeShop{codes: map[string]string{}, blocked: map[string]bool{"staff@example.com": true}, known: map[string]bool{}}
)

func authSrv(t *testing.T) http.Handler {
	t.Helper()
	authOnce.Do(func() {
		_, _ = testPool.Exec(context.Background(), "TRUNCATE otp_challenges, sessions, customers CASCADE")
		app := api.New(testCfg, testPool, testC)
		svc, err := auth.New(testPool, strings.Repeat("s", 32), shop, shop, app.Carts())
		if err != nil {
			t.Fatal(err)
		}
		authHandler = app.WithAuth(svc).Handler()
	})
	return authHandler
}

func call(t *testing.T, h http.Handler, method, path, body string, headers ...string) resp {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.RemoteAddr = "192.0.2.10:5555"
	for i := 0; i+1 < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return resp{rec.Code, rec.Header(), rec.Body.Bytes()}
}

func expect(t *testing.T, r resp, status int, path, method string, out any) {
	t.Helper()
	if r.status != status {
		t.Fatalf("%s %s: status %d, want %d: %s", method, path, r.status, status, r.body)
	}
	st := map[int]string{200: "200", 202: "202", 401: "401", 429: "429"}[status]
	if st == "" {
		st = "default"
	}
	if len(r.body) > 0 {
		if err := contracttest.ValidateResponse(path, method, st, r.body); err != nil {
			t.Fatalf("contract %s %s %s: %v\n%s", method, path, st, err, r.body)
		}
	}
	if out != nil {
		if err := json.Unmarshal(r.body, out); err != nil {
			t.Fatal(err)
		}
	}
}

type challenge struct {
	ChallengeID    string `json:"challengeId"`
	ResendAfterSec int    `json:"resendAfterSec"`
	CodeLength     int    `json:"codeLength"`
}

type tokens struct {
	AccessToken   string `json:"accessToken"`
	RefreshToken  string `json:"refreshToken"`
	ExpiresInSec  int    `json:"expiresInSec"`
	IsNewCustomer bool   `json:"isNewCustomer"`
}

func login(t *testing.T, h http.Handler, email, cartID string) tokens {
	t.Helper()
	var ch challenge
	expect(t, call(t, h, "POST", "/v1/auth/otp/request", `{"email":"`+email+`"}`), 202, "/v1/auth/otp/request", "post", &ch)
	body := `{"challengeId":"` + ch.ChallengeID + `","code":"` + shop.code(strings.ToLower(email)) + `"`
	if cartID != "" {
		body += `,"cartId":"` + cartID + `"`
	}
	var tk tokens
	expect(t, call(t, h, "POST", "/v1/auth/otp/verify", body+"}"), 200, "/v1/auth/otp/verify", "post", &tk)
	return tk
}

func TestAuthOffAnswers503(t *testing.T) {
	r := send(t, "POST", "/v1/auth/otp/request", "", `{"email":"a@example.com"}`)
	if r.status != 503 {
		t.Fatalf("status %d", r.status)
	}
}

func TestLoginMergesGuestCartAndMe(t *testing.T) {
	h := authSrv(t)
	v := products[2].Variants[0].ID
	guest := cartOK(t, send(t, "POST", "/v1/cart/items", "", `{"items":[{"variantId":"`+v+`","quantity":3}]}`), "/v1/cart/items", "post")

	tk := login(t, h, "Knitter@Example.com", guest.ID)
	if tk.AccessToken == "" || tk.RefreshToken == "" || tk.ExpiresInSec != 900 || !tk.IsNewCustomer {
		t.Fatalf("tokens %+v", tk)
	}
	bearer := "Bearer " + tk.AccessToken

	var me struct{ ID, Email string }
	expect(t, call(t, h, "GET", "/v1/me", "", "Authorization", bearer), 200, "/v1/me", "get", &me)
	if me.Email != "knitter@example.com" || me.ID == "" {
		t.Fatalf("me %+v", me)
	}
	// The guest cart now belongs to the customer; the guest id no longer opens it.
	c := cartOK(t, call(t, h, "GET", "/v1/cart", "", "Authorization", bearer), "/v1/cart", "get")
	if len(c.Lines) != 1 || c.Lines[0].Quantity != 3 || c.ID != guest.ID {
		t.Fatalf("customer cart %+v (guest %s)", c, guest.ID)
	}
	anon := cartOK(t, send(t, "GET", "/v1/cart", guest.ID, ""), "/v1/cart", "get")
	if len(anon.Lines) != 0 {
		t.Fatalf("guest id still opens the cart: %+v", anon)
	}
	// Second login on another phone: same customer, same cart, not new.
	time.Sleep(10 * time.Millisecond)
	_, _ = testPool.Exec(context.Background(), "UPDATE otp_challenges SET created_at = created_at - interval '2 minutes'")
	tk2 := login(t, h, "knitter@example.com", "")
	if tk2.IsNewCustomer {
		t.Fatal("second login reported a new customer")
	}
	c2 := cartOK(t, call(t, h, "GET", "/v1/cart", "", "Authorization", "Bearer "+tk2.AccessToken), "/v1/cart", "get")
	if c2.ID != c.ID {
		t.Fatalf("second device sees another cart")
	}
}

func TestBadTokenIs401(t *testing.T) {
	h := authSrv(t)
	for _, path := range []string{"/v1/me", "/v1/cart"} {
		r := call(t, h, "GET", path, "", "Authorization", "Bearer nope")
		if r.status != 401 || r.header.Get("WWW-Authenticate") == "" {
			t.Fatalf("%s: %d %s", path, r.status, r.body)
		}
	}
	// Catalog ignores a stale token.
	if r := call(t, h, "GET", "/v1/catalog/sections", "", "Authorization", "Bearer nope"); r.status != 200 {
		t.Fatalf("catalog with bad token: %d", r.status)
	}
	expect(t, call(t, h, "GET", "/v1/me", ""), 401, "/v1/me", "get", nil)
}

func TestWrongCodeLimitsAndExpiry(t *testing.T) {
	h := authSrv(t)
	var ch challenge
	expect(t, call(t, h, "POST", "/v1/auth/otp/request", `{"email":"limit@example.com"}`), 202, "/v1/auth/otp/request", "post", &ch)
	if ch.CodeLength != 6 || ch.ResendAfterSec != 60 {
		t.Fatalf("challenge %+v", ch)
	}
	// Resend within a minute: 429 with Retry-After.
	r := call(t, h, "POST", "/v1/auth/otp/request", `{"email":"LIMIT@example.com"}`)
	expect(t, r, 429, "/v1/auth/otp/request", "post", nil)
	if r.header.Get("Retry-After") == "" {
		t.Fatal("no Retry-After")
	}
	good := shop.code("limit@example.com")
	wrong := "000000"
	if good == wrong {
		wrong = "111111"
	}
	for i := 0; i < auth.MaxAttempts; i++ {
		expect(t, call(t, h, "POST", "/v1/auth/otp/verify", `{"challengeId":"`+ch.ChallengeID+`","code":"`+wrong+`"}`),
			401, "/v1/auth/otp/verify", "post", nil)
	}
	// After too many wrong codes even the right one is refused.
	var p struct{ Code string }
	expect(t, call(t, h, "POST", "/v1/auth/otp/verify", `{"challengeId":"`+ch.ChallengeID+`","code":"`+good+`"}`),
		401, "/v1/auth/otp/verify", "post", &p)
	if p.Code != "auth.too_many_attempts" {
		t.Fatalf("code %q", p.Code)
	}
	// Expired challenge.
	_, _ = testPool.Exec(context.Background(), "UPDATE otp_challenges SET created_at = created_at - interval '2 minutes', expires_at = now() - interval '1 second' WHERE email = 'limit@example.com'")
	expect(t, call(t, h, "POST", "/v1/auth/otp/request", `{"email":"limit@example.com"}`), 202, "/v1/auth/otp/request", "post", &ch)
	_, _ = testPool.Exec(context.Background(), "UPDATE otp_challenges SET expires_at = now() - interval '1 second' WHERE id = $1::uuid", ch.ChallengeID)
	expect(t, call(t, h, "POST", "/v1/auth/otp/verify", `{"challengeId":"`+ch.ChallengeID+`","code":"`+shop.code("limit@example.com")+`"}`),
		401, "/v1/auth/otp/verify", "post", &p)
	if p.Code != "auth.code_expired" {
		t.Fatalf("code %q", p.Code)
	}
	// Garbage in.
	expect(t, call(t, h, "POST", "/v1/auth/otp/request", `{"email":"not an email"}`), 400, "/v1/auth/otp/request", "post", nil)
	expect(t, call(t, h, "POST", "/v1/auth/otp/verify", `{"challengeId":"x","code":"1"}`), 401, "/v1/auth/otp/verify", "post", nil)
}

func TestMailFailureAndBlockedAccount(t *testing.T) {
	h := authSrv(t)
	shop.mu.Lock()
	shop.failErr = errors.New("smtp down")
	shop.mu.Unlock()
	r := call(t, h, "POST", "/v1/auth/otp/request", `{"email":"mailfail@example.com"}`)
	shop.mu.Lock()
	shop.failErr = nil
	shop.mu.Unlock()
	expect(t, r, 502, "/v1/auth/otp/request", "post", nil)
	// The failed attempt does not block a retry.
	expect(t, call(t, h, "POST", "/v1/auth/otp/request", `{"email":"mailfail@example.com"}`), 202, "/v1/auth/otp/request", "post", nil)

	var ch challenge
	expect(t, call(t, h, "POST", "/v1/auth/otp/request", `{"email":"staff@example.com"}`), 202, "/v1/auth/otp/request", "post", &ch)
	var p struct{ Code string }
	expect(t, call(t, h, "POST", "/v1/auth/otp/verify", `{"challengeId":"`+ch.ChallengeID+`","code":"`+shop.code("staff@example.com")+`"}`),
		403, "/v1/auth/otp/verify", "post", &p)
	if p.Code != "auth.account_unavailable" {
		t.Fatalf("code %q", p.Code)
	}
}

func TestRefreshRotationReuseAndLogout(t *testing.T) {
	h := authSrv(t)
	tk := login(t, h, "rotate@example.com", "")
	var tk2 tokens
	expect(t, call(t, h, "POST", "/v1/auth/refresh", `{"refreshToken":"`+tk.RefreshToken+`"}`), 200, "/v1/auth/refresh", "post", &tk2)
	if tk2.RefreshToken == tk.RefreshToken {
		t.Fatal("refresh token not rotated")
	}
	// Replaying the old refresh token revokes the whole family, including the new one.
	expect(t, call(t, h, "POST", "/v1/auth/refresh", `{"refreshToken":"`+tk.RefreshToken+`"}`), 401, "/v1/auth/refresh", "post", nil)
	expect(t, call(t, h, "POST", "/v1/auth/refresh", `{"refreshToken":"`+tk2.RefreshToken+`"}`), 401, "/v1/auth/refresh", "post", nil)

	_, _ = testPool.Exec(context.Background(), "UPDATE otp_challenges SET created_at = created_at - interval '2 minutes'")
	tk3 := login(t, h, "rotate@example.com", "")
	r := call(t, h, "POST", "/v1/auth/logout", "", "Authorization", "Bearer "+tk3.AccessToken)
	if r.status != 204 {
		t.Fatalf("logout %d %s", r.status, r.body)
	}
	expect(t, call(t, h, "POST", "/v1/auth/refresh", `{"refreshToken":"`+tk3.RefreshToken+`"}`), 401, "/v1/auth/refresh", "post", nil)
}
