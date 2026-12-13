package api

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"strconv"
	"strings"

	"github.com/Vostos007/hollywool-app/bff/internal/auth"
	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
)

// Login by a one-time e-mail code (/v1/auth/*) and the signed-in customer (/v1/me).
// Without auth settings (HW_AUTH_SECRET and the shop module) these routes answer 503 and every
// cart is a guest cart.

type ctxKey int

const authKey ctxKey = 1

// session is what the Authorization header said: no token, a valid token, or a bad one.
type session struct {
	present bool
	claims  *auth.Claims
}

// customerRoutes depend on who is signed in; only they look the session up in the database.
// Public routes (catalog, config) ignore any token.
var customerRoutes = []string{"/v1/cart", "/v1/me", "/v1/auth/logout", "/v1/checkout", "/v1/orders"}

func needsCustomer(path string) bool {
	for _, p := range customerRoutes {
		if path == p || strings.HasPrefix(path, p+"/") {
			return true
		}
	}
	return false
}

// withSession checks "Authorization: Bearer" on customer routes: signature, expiry and that the
// session is not revoked. A bad token is remembered, and those routes answer 401.
func (s *Server) withSession(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := r.Header.Get("Authorization")
		if h == "" || !needsCustomer(r.URL.Path) {
			next.ServeHTTP(w, r)
			return
		}
		st := session{present: true}
		if token, ok := strings.CutPrefix(h, "Bearer "); ok && s.auth != nil {
			c, err := s.auth.Authenticate(r.Context(), strings.TrimSpace(token))
			switch {
			case err == nil:
				st.claims = &c
			case !auth.IsBadToken(err):
				fail(w, r, err)
				return
			}
		}
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), authKey, st)))
	})
}

func sessionFrom(ctx context.Context) session {
	st, _ := ctx.Value(authKey).(session)
	return st
}

// customerFrom returns the signed-in customer, if the request carries a valid access token.
func customerFrom(ctx context.Context) (auth.Claims, bool) {
	st := sessionFrom(ctx)
	if st.claims == nil {
		return auth.Claims{}, false
	}
	return *st.claims, true
}

func sessionInvalid(w http.ResponseWriter) {
	w.Header().Set("WWW-Authenticate", `Bearer error="invalid_token"`)
	writeProblem(w, http.StatusUnauthorized, "Unauthorized", "session expired, sign in again", "auth.session_invalid")
}

// badSession answers 401 when a token was sent but is not valid (expired or forged): the app
// refreshes it instead of silently falling back to a guest cart.
func badSession(w http.ResponseWriter, r *http.Request) bool {
	if st := sessionFrom(r.Context()); st.present && st.claims == nil {
		sessionInvalid(w)
		return true
	}
	return false
}

// requireCustomer answers 401 unless the request has a valid access token.
func requireCustomer(w http.ResponseWriter, r *http.Request) (auth.Claims, bool) {
	c, ok := customerFrom(r.Context())
	if !ok {
		sessionInvalid(w)
	}
	return c, ok
}

func (s *Server) authReady(w http.ResponseWriter) bool {
	if s.auth == nil {
		writeProblem(w, http.StatusServiceUnavailable, "Service Unavailable", "sign-in is not configured", "auth.unavailable")
		return false
	}
	return true
}

func (s *Server) authFail(w http.ResponseWriter, r *http.Request, err error) {
	if e, ok := auth.AsError(err); ok {
		if e.RetryAfter > 0 {
			w.Header().Set("Retry-After", strconv.Itoa(int(e.RetryAfter.Seconds()+0.999)))
		}
		writeProblem(w, e.Status, http.StatusText(e.Status), e.Msg, e.Code)
		return
	}
	fail(w, r, err)
}

func noStoreJSON(w http.ResponseWriter, r *http.Request, status int, v any) {
	b, err := json.Marshal(v)
	if err != nil {
		fail(w, r, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, status, b)
}

// clientIP is the peer address, or the value of the configured proxy header (HW_CLIENT_IP_HEADER)
// when the BFF runs behind the site's nginx. Used only for rate limits.
func (s *Server) clientIP(r *http.Request) string {
	if h := s.cfg.ClientIPHeader; h != "" {
		if v := strings.TrimSpace(r.Header.Get(h)); v != "" && net.ParseIP(v) != nil {
			return v
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

type tokenPair struct {
	AccessToken   string `json:"accessToken"`
	RefreshToken  string `json:"refreshToken"`
	ExpiresInSec  int    `json:"expiresInSec"`
	IsNewCustomer bool   `json:"isNewCustomer"`
}

func pair(t auth.Tokens) tokenPair {
	return tokenPair{t.Access, t.Refresh, int(t.ExpiresIn.Seconds()), t.IsNewCustomer}
}

func (s *Server) requestOtp(w http.ResponseWriter, r *http.Request) {
	if !s.authReady(w) {
		return
	}
	var body struct {
		Email string `json:"email"`
	}
	if !readJSON(w, r, &body) {
		return
	}
	ch, err := s.auth.RequestCode(r.Context(), body.Email, s.clientIP(r))
	if err != nil {
		s.authFail(w, r, err)
		return
	}
	noStoreJSON(w, r, http.StatusAccepted, struct {
		ChallengeID    string `json:"challengeId"`
		DeliveredVia   string `json:"deliveredVia"`
		ResendAfterSec int    `json:"resendAfterSec"`
		CodeLength     int    `json:"codeLength"`
	}{ch.ID, "email", int(ch.ResendAfter.Seconds()), ch.CodeLength})
}

func (s *Server) verifyOtp(w http.ResponseWriter, r *http.Request) {
	if !s.authReady(w) {
		return
	}
	var body struct {
		ChallengeID string `json:"challengeId"`
		Code        string `json:"code"`
		CartID      string `json:"cartId"`
	}
	if !readJSON(w, r, &body) {
		return
	}
	t, err := s.auth.Verify(r.Context(), body.ChallengeID, strings.TrimSpace(body.Code), body.CartID)
	if err != nil {
		s.authFail(w, r, err)
		return
	}
	noStoreJSON(w, r, http.StatusOK, pair(t))
}

func (s *Server) refreshTokens(w http.ResponseWriter, r *http.Request) {
	if !s.authReady(w) {
		return
	}
	var body struct {
		RefreshToken string `json:"refreshToken"`
	}
	if !readJSON(w, r, &body) {
		return
	}
	t, err := s.auth.Refresh(r.Context(), body.RefreshToken)
	if err != nil {
		s.authFail(w, r, err)
		return
	}
	noStoreJSON(w, r, http.StatusOK, pair(t))
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	if !s.authReady(w) {
		return
	}
	c, ok := requireCustomer(w, r)
	if !ok {
		return
	}
	if err := s.auth.Logout(r.Context(), c); err != nil {
		fail(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) me(w http.ResponseWriter, r *http.Request) {
	if !s.authReady(w) {
		return
	}
	c, ok := requireCustomer(w, r)
	if !ok {
		return
	}
	cust, err := s.auth.Customer(r.Context(), c.Subject)
	if err != nil {
		s.authFail(w, r, err)
		return
	}
	b, err := marshal(catalog.Obj{{K: "id", V: cust.ID}, {K: "email", V: cust.Email}})
	if err != nil {
		fail(w, r, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, b)
}
