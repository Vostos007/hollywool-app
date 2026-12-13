package bitrix

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"
)

// Known answer computed with the module's PHP: RequestSignature::sign('bff1', 'POST', '/p?a=1', 1700000000, '{}')
// with secret str_repeat('k', 32). Keeps the Go and PHP sides in step.
func TestSignMatchesModule(t *testing.T) {
	got := Sign("bff1", []byte("kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk"), "post", "/p?a=1", 1700000000, []byte("{}"))
	if got != "59ce097312cf82241be28400c4d8dec4872da9e692ee3204c116c0dad9e16fa9" {
		t.Fatalf("signature %q differs from the PHP module", got)
	}
	if again := Sign("bff1", []byte("kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk"), "POST", "/p?a=1", 1700000000, []byte("{}")); again != got {
		t.Fatal("method must be upper-cased")
	}
}

func TestCallSignsAndUnwraps(t *testing.T) {
	secret := strings.Repeat("t", 32) // test-only value
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		ts, _ := strconv.ParseInt(r.Header.Get("X-Hw-Timestamp"), 10, 64)
		want := Sign("bff1", []byte(secret), r.Method, r.URL.RequestURI(), ts, body)
		if r.Header.Get("X-Hw-Signature") != want || r.Header.Get("X-Hw-Key-Id") != "bff1" {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"status":"error","data":null,"errors":[{"message":"bad signature","code":"HW_AUTH","customData":null}]}`))
			return
		}
		if r.URL.Query().Get("action") == "hollywool:mobileapi.user.resolve" {
			_, _ = w.Write([]byte(`{"status":"success","data":{"userId":42,"created":true,"ambiguous":false},"errors":[]}`))
			return
		}
		w.WriteHeader(http.StatusForbidden)
		_ = json.NewEncoder(w).Encode(map[string]any{"status": "error", "data": nil,
			"errors": []any{map[string]any{"message": "Account is blocked", "code": "HW_ACCOUNT_BLOCKED", "customData": nil}}})
	}))
	defer srv.Close()
	c, err := New(srv.URL, "bff1", secret)
	if err != nil {
		t.Fatal(err)
	}
	u, err := c.ResolveUser(t.Context(), "a@example.invalid")
	if err != nil || u.UserID != 42 || !u.Created {
		t.Fatalf("%+v %v", u, err)
	}
	err = c.SendLoginCode(t.Context(), "a@example.invalid", "123456", 10*time.Minute)
	e, ok := AsError(err)
	if !ok || e.Code != "HW_ACCOUNT_BLOCKED" || e.HTTPStatus != 403 {
		t.Fatalf("%v", err)
	}
}
