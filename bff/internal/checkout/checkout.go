// Package checkout turns the customer's cart into a quote and an order through the shop module.
// The shop engine (Bitrix) is the only source of prices, discounts, bonus limits and the rules of
// the site; the BFF maps ids, keeps quotes for a short time and normalizes the answers to the contract.
package checkout

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/Vostos007/hollywool-app/bff/internal/bitrix"
	"github.com/Vostos007/hollywool-app/bff/internal/cart"
)

const QuoteTTL = 15 * time.Minute

// Shop is the part of the shop module checkout needs (bitrix.Client; a fake in tests).
type Shop interface {
	Quote(ctx context.Context, r bitrix.CheckoutRequest) (bitrix.Quote, error)
	CreateOrder(ctx context.Context, r bitrix.CheckoutRequest, idemKey string) (bitrix.CreatedOrder, error)
	ListOrders(ctx context.Context, userID, beforeID, limit int) (bitrix.OrderList, error)
	GetOrder(ctx context.Context, userID, orderID int) (bitrix.OrderDetails, error)
}

// Settings map shop ids to contract codes. Real values come from the environment.
type Settings struct {
	ShopURL             string         // payment pages are relative to it
	DefaultLocationCode string         // used when the app sends only a city name
	DeliveryServices    map[int]string // shop delivery id -> DeliveryServiceCode
	PaymentKinds        map[int]string // shop pay system id -> PaymentOption.kind (default card_online)
}

// Error is a client error with a stable code and optional details (problems from the shop).
type Error struct {
	Status  int
	Code    string
	Msg     string
	Details any
}

func (e *Error) Error() string { return e.Msg }

func AsError(err error) (*Error, bool) {
	var e *Error
	ok := errors.As(err, &e)
	return e, ok
}

func clientErr(status int, code, msg string) *Error {
	return &Error{Status: status, Code: code, Msg: msg}
}

type Service struct {
	pool  *pgxpool.Pool
	shop  Shop
	carts *cart.Store
	cfg   Settings
	now   func() time.Time
}

func New(pool *pgxpool.Pool, shop Shop, carts *cart.Store, cfg Settings) *Service {
	return &Service{pool: pool, shop: shop, carts: carts, cfg: cfg, now: time.Now}
}

// Customer is who is checking out: the app customer and the shop account behind it.
type Customer struct {
	ID         string
	ShopUserID int
}

// ------------------------------------------------------------------ money

// minor converts a decimal string ("1234.50") to kopecks without floating point.
func minor(s string) (int64, error) {
	r, ok := new(big.Rat).SetString(strings.TrimSpace(s))
	if !ok {
		return 0, fmt.Errorf("bad money %q", s)
	}
	r.Mul(r, big.NewRat(100, 1))
	if !r.IsInt() {
		return 0, fmt.Errorf("money with more than 2 decimals: %q", s)
	}
	return r.Num().Int64(), nil
}

type Money struct {
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
}

func money(s string) (Money, error) {
	m, err := minor(s)
	return Money{AmountMinor: m, Currency: "RUB"}, err
}

// ------------------------------------------------------------------ quote

type Location struct {
	CityName     string `json:"cityName"`
	LocationCode string `json:"locationCode"`
	PostalCode   string `json:"postalCode"`
}

type QuoteRequest struct {
	CartID       string   `json:"cartId"`
	Coupon       string   `json:"coupon"`
	BonusToSpend int      `json:"bonusToSpend"`
	Location     Location `json:"location"`
}

type QuoteLine struct {
	VariantID    string `json:"variantId"`
	Quantity     int    `json:"quantity"`
	Price        Money  `json:"price"`
	Total        Money  `json:"total"`
	DiscountName string `json:"discountName,omitempty"`
}

type DeliveryOption struct {
	ID       string `json:"id"`
	Service  string `json:"service"`
	Name     string `json:"name"`
	Price    Money  `json:"price"`
	Period   string `json:"period,omitempty"`
	NeedsPVZ bool   `json:"needsPickupPoint"`
}

type PaymentOption struct {
	ID   string `json:"id"`
	Kind string `json:"kind"`
	Name string `json:"name"`
}

type Bonus struct {
	Available int `json:"available"`
	MaxSpend  int `json:"maxSpend"`
	Spend     int `json:"spend"`
}

type Quote struct {
	QuoteID         string           `json:"quoteId"`
	Lines           []QuoteLine      `json:"lines"`
	ItemsTotal      Money            `json:"itemsTotal"`
	DiscountTotal   Money            `json:"discountTotal"`
	Bonus           *Bonus           `json:"bonus,omitempty"`
	DeliveryOptions []DeliveryOption `json:"deliveryOptions"`
	PaymentOptions  []PaymentOption  `json:"paymentOptions"`
	Total           Money            `json:"total"`
	ExpiresAt       time.Time        `json:"expiresAt"`
}

var (
	couponRe   = regexp.MustCompile(`^[\p{L}\p{N}_\-]{1,64}$`)
	locationRe = regexp.MustCompile(`^[0-9A-Za-z_]{1,32}$`)
)

func cartHash(lines []cart.Line) string {
	h := sha256.New()
	for _, l := range lines {
		_, _ = fmt.Fprintf(h, "%s\x00%d\n", l.VariantID, l.Quantity)
	}
	return hex.EncodeToString(h.Sum(nil))
}

// shopProblems turns a shop module error into a client error, keeping its problem list.
func shopProblems(err error, fallbackCode string) error {
	e, ok := bitrix.AsError(err)
	if !ok {
		return err
	}
	var custom struct {
		Problems []bitrix.Problem `json:"problems"`
		Fields   map[string]any   `json:"fields"`
	}
	_ = json.Unmarshal(e.CustomData, &custom)
	switch e.Code {
	case "HW_UNAVAILABLE", "HW_SAVE_FAILED":
		return &Error{Status: 409, Code: fallbackCode, Msg: firstMessage(custom.Problems, "some items cannot be ordered"), Details: custom.Problems}
	case "HW_RULES":
		return &Error{Status: 422, Code: "checkout.rules", Msg: firstMessage(custom.Problems, "the order breaks the shop rules"), Details: custom.Problems}
	case "HW_IDEMPOTENCY_MISMATCH":
		return clientErr(422, "request.idempotency_mismatch", "Idempotency-Key reused with a different order")
	case "HW_IN_PROGRESS":
		return clientErr(409, "checkout.in_progress", "the same order is being placed, try again in a moment")
	case "HW_VALIDATION":
		return &Error{Status: 400, Code: "request.invalid", Msg: "the shop refused the request", Details: custom.Fields}
	}
	return err
}

func firstMessage(p []bitrix.Problem, def string) string {
	if len(p) > 0 && p[0].Message != "" {
		return p[0].Message
	}
	return def
}

// Quote prices the customer's cart with the shop engine and stores the quote for an order.
func (s *Service) Quote(ctx context.Context, c Customer, in QuoteRequest) (Quote, error) {
	loc := strings.TrimSpace(in.Location.LocationCode)
	if loc == "" {
		loc = s.cfg.DefaultLocationCode
	}
	switch {
	case !locationRe.MatchString(loc):
		return Quote{}, clientErr(400, "request.invalid", "location.locationCode: unknown location")
	case in.Coupon != "" && !couponRe.MatchString(in.Coupon):
		return Quote{}, clientErr(400, "request.invalid", "coupon: invalid")
	case in.BonusToSpend < 0 || in.BonusToSpend > 1_000_000:
		return Quote{}, clientErr(400, "request.invalid", "bonusToSpend: out of range")
	}
	lines, err := s.carts.CustomerLines(ctx, c.ID)
	if err != nil {
		return Quote{}, err
	}
	if len(lines) == 0 {
		return Quote{}, clientErr(409, "checkout.cart_empty", "the cart is empty")
	}
	req := bitrix.CheckoutRequest{UserID: c.ShopUserID, LocationCode: loc, PostalCode: in.Location.PostalCode,
		Coupon: in.Coupon, BonusToSpend: in.BonusToSpend}
	variantOf := map[int]string{}
	var missing []string
	for _, l := range lines {
		if l.ShopID <= 0 {
			missing = append(missing, l.VariantID)
			continue
		}
		req.Lines = append(req.Lines, bitrix.Line{ProductID: l.ShopID, Quantity: l.Quantity})
		variantOf[l.ShopID] = l.VariantID
	}
	if len(missing) > 0 {
		return Quote{}, &Error{Status: 409, Code: "checkout.lines_unavailable", Msg: "some items cannot be ordered in the app",
			Details: map[string]any{"variantIds": missing}}
	}

	q, err := s.shop.Quote(ctx, req)
	if err != nil {
		return Quote{}, shopProblems(err, "checkout.lines_unavailable")
	}
	if len(q.Problems) > 0 {
		return Quote{}, &Error{Status: 409, Code: "checkout.lines_unavailable", Msg: firstMessage(q.Problems, "some items cannot be ordered"), Details: q.Problems}
	}
	out, deliveryIDs, paymentIDs, err := s.normalize(q, variantOf)
	if err != nil {
		return Quote{}, fmt.Errorf("shop quote: %w", err)
	}
	out.QuoteID = cart.NewID()
	out.ExpiresAt = s.now().Add(QuoteTTL).UTC().Truncate(time.Second)
	reqJSON, err := json.Marshal(req)
	if err != nil {
		return Quote{}, err
	}
	varJSON, err := json.Marshal(variantOf)
	if err != nil {
		return Quote{}, err
	}
	if _, err := s.pool.Exec(ctx, `INSERT INTO quotes (id, customer_id, cart_hash, request, delivery_ids, payment_ids, variants, expires_at)
		VALUES ($1::uuid, $2::uuid, $3, $4::jsonb, $5, $6, $7::jsonb, $8)`,
		out.QuoteID, c.ID, cartHash(lines), string(reqJSON), deliveryIDs, paymentIDs, string(varJSON), out.ExpiresAt); err != nil {
		return Quote{}, err
	}
	return out, nil
}

func (s *Service) normalize(q bitrix.Quote, variantOf map[int]string) (Quote, []int32, []int32, error) {
	var out Quote
	var err error
	if out.ItemsTotal, err = money(q.ItemsTotal); err != nil {
		return out, nil, nil, err
	}
	if out.DiscountTotal, err = money(q.DiscountTotal); err != nil {
		return out, nil, nil, err
	}
	if out.Total, err = money(q.Total); err != nil {
		return out, nil, nil, err
	}
	for _, l := range q.Lines {
		ql := QuoteLine{VariantID: variantOf[l.ProductID], Quantity: int(l.Quantity)}
		if ql.VariantID == "" {
			ql.VariantID = "shop-" + strconv.Itoa(l.ProductID) // a gift or a line the shop added
		}
		if ql.Price, err = money(l.Price); err != nil {
			return out, nil, nil, err
		}
		if ql.Total, err = money(l.Total); err != nil {
			return out, nil, nil, err
		}
		if l.DiscountName != nil {
			ql.DiscountName = *l.DiscountName
		}
		out.Lines = append(out.Lines, ql)
	}
	var appIDs []int
	if q.Site != nil {
		appIDs = q.Site.AppDeliveryIDs
		if b := q.Site.Bonus; b != nil {
			out.Bonus = &Bonus{Available: b.Available, MaxSpend: b.MaxSpend, Spend: b.Spend}
		}
	}
	out.DeliveryOptions = []DeliveryOption{}
	var deliveryIDs []int32
	for _, d := range q.DeliveryOptions {
		service, known := s.cfg.DeliveryServices[d.ID]
		if d.Price == nil || d.Error != nil || !known || (appIDs != nil && !slices.Contains(appIDs, d.ID)) {
			continue
		}
		price, err := money(*d.Price)
		if err != nil {
			return out, nil, nil, err
		}
		opt := DeliveryOption{ID: strconv.Itoa(d.ID), Service: service, Name: d.Name, Price: price,
			NeedsPVZ: strings.HasSuffix(service, "_pickup") && service != "store_pickup"}
		if d.Period != nil {
			opt.Period = *d.Period
		}
		out.DeliveryOptions = append(out.DeliveryOptions, opt)
		deliveryIDs = append(deliveryIDs, int32(d.ID)) //nolint:gosec // shop ids are small
	}
	out.PaymentOptions = []PaymentOption{}
	var paymentIDs []int32
	for _, p := range q.PaymentOptions {
		kind := s.cfg.PaymentKinds[p.ID]
		if kind == "" {
			kind = "card_online"
		}
		out.PaymentOptions = append(out.PaymentOptions, PaymentOption{ID: strconv.Itoa(p.ID), Kind: kind, Name: p.Name})
		paymentIDs = append(paymentIDs, int32(p.ID)) //nolint:gosec // shop ids are small
	}
	return out, deliveryIDs, paymentIDs, nil
}

// ------------------------------------------------------------------ order

type CreateOrderRequest struct {
	QuoteID          string            `json:"quoteId"`
	DeliveryOptionID string            `json:"deliveryOptionId"`
	PickupPointID    string            `json:"pickupPointId"`
	Address          *bitrix.Address   `json:"address"`
	PaymentOptionID  string            `json:"paymentOptionId"`
	Recipient        *bitrix.Recipient `json:"recipient"`
	Comment          string            `json:"comment"`
}

type PaymentAction struct {
	Kind string `json:"kind"`
	URL  string `json:"url,omitempty"`
}

type Order struct {
	ID            string         `json:"id"`
	Number        string         `json:"number"`
	CreatedAt     time.Time      `json:"createdAt"`
	Status        string         `json:"status"`
	Total         Money          `json:"total"`
	ItemCount     int            `json:"itemCount"`
	Lines         []OrderLine    `json:"lines,omitempty"`
	Delivery      *OrderDelivery `json:"delivery,omitempty"`
	PaymentAction *PaymentAction `json:"paymentAction,omitempty"`
}

type OrderLine struct {
	VariantID string `json:"variantId"`
	Name      string `json:"name"`
	Quantity  int    `json:"quantity"`
	Total     Money  `json:"total"`
}

type OrderDelivery struct {
	Service string `json:"service"`
}

type OrderCreated struct {
	Order         Order         `json:"order"`
	PaymentAction PaymentAction `json:"paymentAction"`
}

var phoneJunk = strings.NewReplacer(" ", "", "-", "", "(", "", ")", "")

// NormalizePhone accepts Russian numbers as people type them and returns +7XXXXXXXXXX (or another E.164).
func NormalizePhone(s string) (string, bool) {
	p := phoneJunk.Replace(strings.TrimSpace(s))
	if len(p) == 11 && (p[0] == '8' || p[0] == '7') {
		p = "+7" + p[1:]
	} else if len(p) == 10 && p[0] == '9' {
		p = "+7" + p
	}
	if !strings.HasPrefix(p, "+") {
		p = "+" + p
	}
	if len(p) < 11 || len(p) > 16 {
		return "", false
	}
	for _, r := range p[1:] {
		if r < '0' || r > '9' {
			return "", false
		}
	}
	return p, true
}

var uuidRe = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

// CreateOrder places an order from a quote. The Idempotency-Key goes to the shop module unchanged:
// a retry with the same key and body returns the same order, never a second one.
func (s *Service) CreateOrder(ctx context.Context, c Customer, idemKey string, in CreateOrderRequest) (OrderCreated, error) {
	if !uuidRe.MatchString(idemKey) {
		return OrderCreated{}, clientErr(400, "request.invalid", "Idempotency-Key: a UUID is required")
	}
	if !cart.ValidID(in.QuoteID) {
		return OrderCreated{}, clientErr(400, "request.invalid", "quoteId: invalid")
	}
	if in.Recipient == nil || strings.TrimSpace(in.Recipient.Name) == "" || len(in.Recipient.Name) > 200 {
		return OrderCreated{}, clientErr(400, "request.invalid", "recipient.name: required")
	}
	phone, ok := NormalizePhone(in.Recipient.Phone)
	if !ok {
		return OrderCreated{}, clientErr(400, "request.invalid", "recipient.phone: invalid")
	}
	if len(in.Comment) > 1000 {
		return OrderCreated{}, clientErr(400, "request.invalid", "comment: too long")
	}
	deliveryID, err1 := strconv.Atoi(in.DeliveryOptionID)
	paymentID, err2 := strconv.Atoi(in.PaymentOptionID)
	if err1 != nil || err2 != nil {
		return OrderCreated{}, clientErr(400, "request.invalid", "deliveryOptionId and paymentOptionId are required")
	}

	var reqJSON, varJSON []byte
	var hash string
	var deliveryIDs, paymentIDs []int32
	var expired bool
	err := s.pool.QueryRow(ctx, `SELECT request, variants, cart_hash, delivery_ids, payment_ids, expires_at <= now()
		FROM quotes WHERE id = $1::uuid AND customer_id = $2::uuid`, in.QuoteID, c.ID).
		Scan(&reqJSON, &varJSON, &hash, &deliveryIDs, &paymentIDs, &expired)
	if errors.Is(err, pgx.ErrNoRows) {
		return OrderCreated{}, clientErr(409, "checkout.quote_expired", "prices may have changed, check the order again")
	}
	if err != nil {
		return OrderCreated{}, err
	}
	if !slices.Contains(deliveryIDs, int32(deliveryID)) || !slices.Contains(paymentIDs, int32(paymentID)) { //nolint:gosec // compared, not stored
		return OrderCreated{}, clientErr(400, "request.invalid", "delivery or payment is not among the quote's options")
	}
	var req bitrix.CheckoutRequest
	var variantOf map[int]string
	if err := json.Unmarshal(reqJSON, &req); err != nil {
		return OrderCreated{}, err
	}
	if err := json.Unmarshal(varJSON, &variantOf); err != nil {
		return OrderCreated{}, err
	}
	lines, err := s.carts.CustomerLines(ctx, c.ID)
	if err != nil {
		return OrderCreated{}, err
	}
	// An expired quote or a changed cart is refused, unless this is a retry of an order the shop may
	// already have placed: the module answers a replay from its idempotency record either way.
	stale := expired || cartHash(lines) != hash
	req.DeliveryID, req.PaySystemID = deliveryID, paymentID
	req.PickupPointID, req.Address, req.Comment = in.PickupPointID, in.Address, strings.TrimSpace(in.Comment)
	req.Recipient = &bitrix.Recipient{Name: strings.TrimSpace(in.Recipient.Name), Phone: phone, Email: strings.TrimSpace(in.Recipient.Email)}

	replay, err := s.seen(ctx, idemKey, c.ID)
	if err != nil {
		return OrderCreated{}, err
	}
	if stale && !replay {
		if expired {
			return OrderCreated{}, clientErr(409, "checkout.quote_expired", "prices may have changed, check the order again")
		}
		return OrderCreated{}, clientErr(409, "checkout.quote_stale", "the cart changed, check the order again")
	}
	if err := s.remember(ctx, idemKey, c.ID, in.QuoteID); err != nil {
		return OrderCreated{}, err
	}

	created, err := s.shop.CreateOrder(ctx, req, idemKey)
	if err != nil {
		return OrderCreated{}, shopProblems(err, "checkout.lines_unavailable")
	}
	ordered := map[string]int{}
	count := 0
	for _, l := range req.Lines {
		if v := variantOf[l.ProductID]; v != "" {
			ordered[v] += l.Quantity
		}
		count += l.Quantity
	}
	if err := s.carts.RemoveOrdered(context.WithoutCancel(ctx), c.ID, ordered); err != nil {
		slog.Error("ordered lines not removed from the cart", "err", err) // the order exists; never fail it now
	}
	total, err := money(created.Total)
	if err != nil {
		return OrderCreated{}, fmt.Errorf("shop order: %w", err)
	}
	action := s.paymentAction(created.Payments)
	o := Order{ID: strconv.Itoa(created.OrderID), Number: created.Number, CreatedAt: s.now().UTC().Truncate(time.Second),
		Status: "created", Total: total, ItemCount: count}
	if action.Kind == "open_url" {
		o.Status = "awaiting_payment"
	}
	return OrderCreated{Order: o, PaymentAction: action}, nil
}

// seen / remember keep which Idempotency-Keys a customer used, so a retry after a lost answer is
// sent to the shop (which replays it) even if the cart has been emptied by the first attempt.
func (s *Service) seen(ctx context.Context, key, customerID string) (bool, error) {
	var n int
	err := s.pool.QueryRow(ctx, "SELECT count(*) FROM order_attempts WHERE idem_key = $1::uuid AND customer_id = $2::uuid",
		key, customerID).Scan(&n)
	return n > 0, err
}

func (s *Service) remember(ctx context.Context, key, customerID, quoteID string) error {
	tag, err := s.pool.Exec(ctx, `INSERT INTO order_attempts (idem_key, customer_id, quote_id) VALUES ($1::uuid, $2::uuid, $3::uuid)
		ON CONFLICT (idem_key) DO NOTHING`, key, customerID, quoteID)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		var owner string
		if err := s.pool.QueryRow(ctx, "SELECT customer_id::text FROM order_attempts WHERE idem_key = $1::uuid", key).Scan(&owner); err != nil {
			return err
		}
		if owner != customerID {
			return clientErr(422, "request.idempotency_mismatch", "Idempotency-Key already used")
		}
	}
	return nil
}

func (s *Service) paymentAction(ps []bitrix.Payment) PaymentAction {
	for _, p := range ps {
		if !p.Paid && p.PayPath != nil && *p.PayPath != "" && s.cfg.ShopURL != "" {
			return PaymentAction{Kind: "open_url", URL: strings.TrimRight(s.cfg.ShopURL, "/") + "/" + strings.TrimLeft(*p.PayPath, "/")}
		}
	}
	return PaymentAction{Kind: "none"}
}

// ------------------------------------------------------------------ history

func status(statusID string, canceled, paid bool) string {
	switch {
	case canceled:
		return "cancelled"
	case statusID == "F":
		return "delivered"
	case paid:
		return "paid"
	case statusID == "N":
		return "created"
	}
	return "processing"
}

type OrderPage struct {
	Items      []Order `json:"items"`
	NextCursor *string `json:"nextCursor"`
}

// Orders lists the customer's orders, newest first. The cursor is the shop order id to continue below.
func (s *Service) Orders(ctx context.Context, c Customer, cursor string, limit int) (OrderPage, error) {
	before := 0
	if cursor != "" {
		n, err := strconv.Atoi(cursor)
		if err != nil || n <= 0 {
			return OrderPage{}, clientErr(400, "request.invalid", "cursor: invalid")
		}
		before = n
	}
	l, err := s.shop.ListOrders(ctx, c.ShopUserID, before, min(max(limit, 1), 50))
	if err != nil {
		return OrderPage{}, err
	}
	page := OrderPage{Items: []Order{}}
	for _, it := range l.Items {
		total, err := money(it.Total)
		if err != nil {
			return OrderPage{}, err
		}
		created, _ := time.Parse(time.RFC3339, it.CreatedAt)
		page.Items = append(page.Items, Order{ID: strconv.Itoa(it.ID), Number: it.Number, CreatedAt: created.UTC(),
			Status: status(it.StatusID, it.Canceled, it.Paid), Total: total})
	}
	if l.NextBeforeID != nil {
		c := strconv.Itoa(*l.NextBeforeID)
		page.NextCursor = &c
	}
	return page, nil
}

// Order returns one order of the customer; someone else's order is "not found".
func (s *Service) Order(ctx context.Context, c Customer, id string) (Order, error) {
	n, err := strconv.Atoi(id)
	if err != nil || n <= 0 {
		return Order{}, clientErr(404, "order.not_found", "order not found")
	}
	d, err := s.shop.GetOrder(ctx, c.ShopUserID, n)
	if e, ok := bitrix.AsError(err); ok && e.HTTPStatus == 404 {
		return Order{}, clientErr(404, "order.not_found", "order not found")
	}
	if err != nil {
		return Order{}, err
	}
	total, err := money(d.Total)
	if err != nil {
		return Order{}, err
	}
	ids := make([]int, 0, len(d.Lines))
	for _, l := range d.Lines {
		ids = append(ids, l.ProductID)
	}
	variantOf, err := s.variantsByShopID(ctx, ids)
	if err != nil {
		return Order{}, err
	}
	created, _ := time.Parse(time.RFC3339, d.CreatedAt) // zero time until the module sends it
	o := Order{ID: strconv.Itoa(d.ID), Number: d.Number, CreatedAt: created.UTC(), Status: status(d.StatusID, d.Canceled, d.Paid), Total: total}
	for _, l := range d.Lines {
		lt, err := money(l.Total)
		if err != nil {
			return Order{}, err
		}
		v := variantOf[l.ProductID]
		if v == "" {
			v = "shop-" + strconv.Itoa(l.ProductID)
		}
		o.Lines = append(o.Lines, OrderLine{VariantID: v, Name: l.Name, Quantity: int(l.Quantity), Total: lt})
		o.ItemCount += int(l.Quantity)
	}
	if d.DeliveryID != nil {
		if svc, ok := s.cfg.DeliveryServices[*d.DeliveryID]; ok {
			o.Delivery = &OrderDelivery{Service: svc}
		}
	}
	if a := s.paymentAction(d.Payments); a.Kind == "open_url" && !d.Canceled {
		o.PaymentAction = &a
	}
	return o, nil
}

func (s *Service) variantsByShopID(ctx context.Context, ids []int) (map[int]string, error) {
	out := map[int]string{}
	if len(ids) == 0 {
		return out, nil
	}
	rows, err := s.pool.Query(ctx, "SELECT shop_product_id, id FROM variants WHERE shop_product_id = ANY($1)", ids)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var sid int
		var vid string
		if err := rows.Scan(&sid, &vid); err != nil {
			return nil, err
		}
		out[sid] = vid
	}
	return out, rows.Err()
}

// ParseIDMap reads "2=store_pickup,5=cdek_pickup" (environment settings).
func ParseIDMap(s string) (map[int]string, error) {
	out := map[int]string{}
	for part := range strings.SplitSeq(s, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		k, v, ok := strings.Cut(part, "=")
		id, err := strconv.Atoi(strings.TrimSpace(k))
		if !ok || err != nil || id <= 0 || strings.TrimSpace(v) == "" {
			return nil, fmt.Errorf("bad id map entry %q", part)
		}
		out[id] = strings.TrimSpace(v)
	}
	return out, nil
}
