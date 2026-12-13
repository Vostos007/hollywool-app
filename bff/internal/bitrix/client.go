// Package bitrix calls the shop module hollywool.mobileapi (bitrix-module/ in this repo).
// Every call is POST + JSON, signed with HMAC-SHA256 (see lib/Domain/Auth/RequestSignature.php):
// canonical = METHOD \n PATH?QUERY \n TIMESTAMP \n KEY_ID \n sha256hex(body).
package bitrix

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const actionPath = "/bitrix/services/main/ajax.php?action=hollywool:mobileapi."

// Error is a failure reported by the module (Bitrix envelope with status "error").
type Error struct {
	HTTPStatus int
	Code       string
	Message    string
	CustomData json.RawMessage
}

func (e *Error) Error() string {
	return fmt.Sprintf("shop module: %s (%s, HTTP %d)", e.Message, e.Code, e.HTTPStatus)
}

// AsError returns the module error inside err, if any.
func AsError(err error) (*Error, bool) {
	var e *Error
	ok := errors.As(err, &e)
	return e, ok
}

type Client struct {
	base   string
	keyID  string
	secret []byte
	http   *http.Client
	now    func() time.Time
}

// New returns a client for baseURL (scheme and host of the shop, no trailing slash).
// keyID and secret come from the private environment, never from this repo.
func New(baseURL, keyID, secret string) (*Client, error) {
	if baseURL == "" || keyID == "" || len(secret) < 32 {
		return nil, errors.New("bitrix: base URL, key id and a secret of at least 32 bytes are required")
	}
	return &Client{
		base:   strings.TrimRight(baseURL, "/"),
		keyID:  keyID,
		secret: []byte(secret),
		http:   &http.Client{Timeout: 20 * time.Second},
		now:    time.Now,
	}, nil
}

// Sign returns the signature headers for one request (exported for the test double).
func Sign(keyID string, secret []byte, method, pathWithQuery string, ts int64, body []byte) string {
	sum := sha256.Sum256(body)
	canonical := strings.ToUpper(method) + "\n" + pathWithQuery + "\n" + strconv.FormatInt(ts, 10) + "\n" +
		keyID + "\n" + hex.EncodeToString(sum[:])
	m := hmac.New(sha256.New, secret)
	m.Write([]byte(canonical))
	return hex.EncodeToString(m.Sum(nil))
}

type envelope struct {
	Status string          `json:"status"`
	Data   json.RawMessage `json:"data"`
	Errors []struct {
		Message    string          `json:"message"`
		Code       any             `json:"code"`
		CustomData json.RawMessage `json:"customData"`
	} `json:"errors"`
}

// Call runs controller.action with body and decodes data into out. idemKey is sent as Idempotency-Key.
func (c *Client) Call(ctx context.Context, action string, body, out any, idemKey string) error {
	payload, err := json.Marshal(body)
	if err != nil {
		return err
	}
	path := actionPath + action
	ts := c.now().Unix()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+path, bytes.NewReader(payload))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("X-Hw-Key-Id", c.keyID)
	req.Header.Set("X-Hw-Timestamp", strconv.FormatInt(ts, 10))
	req.Header.Set("X-Hw-Signature", Sign(c.keyID, c.secret, http.MethodPost, path, ts, payload))
	if idemKey != "" {
		req.Header.Set("Idempotency-Key", idemKey)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return fmt.Errorf("shop module %s: %w", action, err)
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return fmt.Errorf("shop module %s: %w", action, err)
	}
	var env envelope
	if err := json.Unmarshal(raw, &env); err != nil {
		return &Error{HTTPStatus: resp.StatusCode, Code: "HW_BAD_RESPONSE", Message: "not a Bitrix JSON envelope"}
	}
	if env.Status != "success" {
		e := &Error{HTTPStatus: resp.StatusCode, Code: "HW_UNKNOWN", Message: "error without details"}
		if len(env.Errors) > 0 {
			e.Code, e.Message, e.CustomData = fmt.Sprint(env.Errors[0].Code), env.Errors[0].Message, env.Errors[0].CustomData
		}
		return e
	}
	if out == nil {
		return nil
	}
	if err := json.Unmarshal(env.Data, out); err != nil {
		return fmt.Errorf("shop module %s: decode data: %w", action, err)
	}
	return nil
}

// ResolvedUser is the shop account behind a verified e-mail.
type ResolvedUser struct {
	UserID    int  `json:"userId"`
	Created   bool `json:"created"`
	Ambiguous bool `json:"ambiguous"`
}

// ResolveUser finds or creates the shop account for an e-mail the BFF has already verified.
func (c *Client) ResolveUser(ctx context.Context, email string) (ResolvedUser, error) {
	var u ResolvedUser
	err := c.Call(ctx, "user.resolve", map[string]any{"email": email}, &u, "")
	return u, err
}

// SendLoginCode asks the shop to mail a login code with its usual sender.
func (c *Client) SendLoginCode(ctx context.Context, email, code string, ttl time.Duration) error {
	return c.Call(ctx, "auth.sendCode",
		map[string]any{"email": email, "code": code, "ttlMinutes": int(ttl.Minutes())}, nil, "")
}
