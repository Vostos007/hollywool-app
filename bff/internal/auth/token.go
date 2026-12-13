package auth

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"time"
)

// Access tokens are JWT (HS256) with the customer id and the session id. They live 15 minutes,
// so a logout or a revoked session stops working quickly without a lookup on every request.

const issuer = "hollywool-bff"

type Claims struct {
	Subject   string `json:"sub"`
	SessionID string `json:"sid"`
	Issuer    string `json:"iss"`
	IssuedAt  int64  `json:"iat"`
	ExpiresAt int64  `json:"exp"`
}

var b64 = base64.RawURLEncoding

var jwtHeader = b64.EncodeToString([]byte(`{"alg":"HS256","typ":"JWT"}`))

func signJWT(secret []byte, c Claims) (string, error) {
	payload, err := json.Marshal(c)
	if err != nil {
		return "", err
	}
	unsigned := jwtHeader + "." + b64.EncodeToString(payload)
	m := hmac.New(sha256.New, secret)
	m.Write([]byte(unsigned))
	return unsigned + "." + b64.EncodeToString(m.Sum(nil)), nil
}

var errBadToken = errors.New("invalid access token")

// IsBadToken says the token itself is invalid (forged, expired, revoked), not that a lookup failed.
func IsBadToken(err error) bool { return errors.Is(err, errBadToken) }

func parseJWT(secret []byte, token string, now time.Time) (Claims, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 || parts[0] != jwtHeader {
		return Claims{}, errBadToken
	}
	m := hmac.New(sha256.New, secret)
	m.Write([]byte(parts[0] + "." + parts[1]))
	sig, err := b64.DecodeString(parts[2])
	if err != nil || !hmac.Equal(sig, m.Sum(nil)) {
		return Claims{}, errBadToken
	}
	raw, err := b64.DecodeString(parts[1])
	if err != nil {
		return Claims{}, errBadToken
	}
	var c Claims
	if err := json.Unmarshal(raw, &c); err != nil || c.Issuer != issuer || c.Subject == "" {
		return Claims{}, errBadToken
	}
	if now.Unix() >= c.ExpiresAt {
		return Claims{}, errBadToken
	}
	return c, nil
}
