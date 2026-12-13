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
	basic  string // optional "user:password" of a stand behind HTTP basic auth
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

// WithBasicAuth sets HTTP basic auth ("user:password") for a test stand behind it. The module
// signature is still required; basic auth only opens the stand's web server.
func (c *Client) WithBasicAuth(userPass string) *Client {
	c.basic = userPass
	return c
}

// BaseURL is the shop address (payment pages are relative to it).
func (c *Client) BaseURL() string { return c.base }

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
	if u, p, ok := strings.Cut(c.basic, ":"); ok {
		req.SetBasicAuth(u, p)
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

// ---------------------------------------------------------------- checkout and orders

// Line is one cart line in shop terms.
type Line struct {
	ProductID int `json:"productId"`
	Quantity  int `json:"quantity"`
}

// CheckoutRequest is the body of checkout.quote and order.create (lib/Domain/Checkout/CheckoutRequest.php).
type CheckoutRequest struct {
	UserID        int        `json:"userId"`
	Lines         []Line     `json:"lines"`
	LocationCode  string     `json:"locationCode"`
	PostalCode    string     `json:"postalCode,omitempty"`
	Coupon        string     `json:"coupon,omitempty"`
	BonusToSpend  int        `json:"bonusToSpend,omitempty"`
	DeliveryID    int        `json:"deliveryId,omitempty"`
	PaySystemID   int        `json:"paySystemId,omitempty"`
	PickupPointID string     `json:"pickupPointId,omitempty"`
	Recipient     *Recipient `json:"recipient,omitempty"`
	Address       *Address   `json:"address,omitempty"`
	Comment       string     `json:"comment,omitempty"`
}

type Recipient struct {
	Name  string `json:"name"`
	Phone string `json:"phone"`
	Email string `json:"email,omitempty"`
}

type Address struct {
	Line       string `json:"line,omitempty"`
	Apartment  string `json:"apartment,omitempty"`
	PostalCode string `json:"postalCode,omitempty"`
}

// QuoteLine and the totals are money as decimal strings ("123.00").
type QuoteLine struct {
	ProductID    int     `json:"productId"`
	Name         string  `json:"name"`
	Quantity     float64 `json:"quantity"`
	BasePrice    string  `json:"basePrice"`
	Price        string  `json:"price"`
	Total        string  `json:"total"`
	DiscountName *string `json:"discountName"`
}

type DeliveryOption struct {
	ID     int     `json:"id"`
	Name   string  `json:"name"`
	Code   string  `json:"code"`
	Price  *string `json:"price"`
	Period *string `json:"period"`
	Error  *string `json:"error"`
}

type PaymentOption struct {
	ID         int    `json:"id"`
	Name       string `json:"name"`
	ActionFile string `json:"actionFile"`
}

type Problem struct {
	Code    string          `json:"code"`
	Message string          `json:"message"`
	Details json.RawMessage `json:"details"`
}

type Quote struct {
	Currency        string           `json:"currency"`
	Lines           []QuoteLine      `json:"lines"`
	ItemsBaseTotal  string           `json:"itemsBaseTotal"`
	ItemsTotal      string           `json:"itemsTotal"`
	DiscountTotal   string           `json:"discountTotal"`
	DeliveryPrice   string           `json:"deliveryPrice"`
	Total           string           `json:"total"`
	DeliveryOptions []DeliveryOption `json:"deliveryOptions"`
	PaymentOptions  []PaymentOption  `json:"paymentOptions"`
	Problems        []Problem        `json:"problems"`
	Site            *struct {
		Bonus *struct {
			Available int `json:"available"`
			MaxSpend  int `json:"maxSpend"`
			Spend     int `json:"spend"`
		} `json:"bonus"`
		AppDeliveryIDs []int `json:"appDeliveryIds"`
	} `json:"site"`
}

type Payment struct {
	ID          int     `json:"id"`
	PaySystemID int     `json:"paySystemId"`
	Sum         string  `json:"sum"`
	Paid        bool    `json:"paid"`
	PayPath     *string `json:"payPath"`
}

type CreatedOrder struct {
	Quote
	OrderID  int       `json:"orderId"`
	Number   string    `json:"number"`
	Payments []Payment `json:"payments"`
}

type OrderSummary struct {
	ID        int    `json:"id"`
	Number    string `json:"number"`
	CreatedAt string `json:"createdAt"`
	StatusID  string `json:"statusId"`
	Canceled  bool   `json:"canceled"`
	Paid      bool   `json:"paid"`
	Total     string `json:"total"`
	Currency  string `json:"currency"`
}

type OrderList struct {
	Items        []OrderSummary `json:"items"`
	NextBeforeID *int           `json:"nextBeforeId"`
}

type OrderDetails struct {
	Quote
	ID             int       `json:"id"`
	Number         string    `json:"number"`
	CreatedAt      string    `json:"createdAt"` // sent by module versions after 0.1.2
	StatusID       string    `json:"statusId"`
	Canceled       bool      `json:"canceled"`
	Paid           bool      `json:"paid"`
	DeliveryID     *int      `json:"deliveryId"`
	TrackingNumber *string   `json:"trackingNumber"`
	Payments       []Payment `json:"payments"`
}

func (c *Client) Quote(ctx context.Context, r CheckoutRequest) (Quote, error) {
	var q Quote
	err := c.Call(ctx, "checkout.quote", r, &q, "")
	return q, err
}

// CreateOrder places the order; the same idemKey and body return the first result.
func (c *Client) CreateOrder(ctx context.Context, r CheckoutRequest, idemKey string) (CreatedOrder, error) {
	var o CreatedOrder
	err := c.Call(ctx, "order.create", r, &o, idemKey)
	return o, err
}

func (c *Client) ListOrders(ctx context.Context, userID, beforeID, limit int) (OrderList, error) {
	body := map[string]any{"userId": userID, "limit": limit}
	if beforeID > 0 {
		body["beforeId"] = beforeID
	}
	var l OrderList
	err := c.Call(ctx, "order.list", body, &l, "")
	return l, err
}

func (c *Client) GetOrder(ctx context.Context, userID, orderID int) (OrderDetails, error) {
	var o OrderDetails
	err := c.Call(ctx, "order.get", map[string]any{"userId": userID, "orderId": orderID}, &o, "")
	return o, err
}
