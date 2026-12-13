// Package cart keeps shopping carts in PostgreSQL. Prices and stock come from the catalog read model,
// so the cart shows an estimate; the final total is the shop engine's checkout quote.
package cart

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"slices"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
)

const (
	MaxLines    = 200 // same limit as the shop module's checkout request
	MaxQuantity = 999
	MaxAddItems = 100
	// EstimateNote reminds the buyer that discounts, gifts and bonuses are confirmed at checkout.
	EstimateNote = "Итог со скидками, подарками и бонусами покажем при оформлении"
)

// Services a cart line may ask for.
var knownServices = map[string]bool{"hank_winding": true}

var uuidRe = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

// Error is a client error with a stable code for the app.
type Error struct {
	Status int
	Code   string
	Msg    string
}

func (e *Error) Error() string { return e.Msg }

func clientErr(status int, code, format string, a ...any) error {
	return &Error{Status: status, Code: code, Msg: fmt.Sprintf(format, a...)}
}

// AsError returns the client error inside err, if any.
func AsError(err error) (*Error, bool) {
	var e *Error
	ok := errors.As(err, &e)
	return e, ok
}

type Item struct {
	VariantID string   `json:"variantId"`
	Quantity  int      `json:"quantity"`
	Services  []string `json:"services,omitempty"`
}

// Patch changes one line; nil fields stay as they are.
type Patch struct {
	Quantity *int      `json:"quantity"`
	Services *[]string `json:"services"`
}

func validServices(s []string) error {
	for _, x := range s {
		if !knownServices[x] {
			return clientErr(400, "request.invalid", "unknown service: %s", x)
		}
	}
	return nil
}

func normServices(s []string) []string {
	out := []string{}
	for _, x := range s {
		if !slices.Contains(out, x) {
			out = append(out, x)
		}
	}
	slices.Sort(out)
	return out
}

// ValidateItems checks an "add items" request.
func ValidateItems(items []Item) error {
	if len(items) == 0 || len(items) > MaxAddItems {
		return clientErr(400, "request.invalid", "items: 1..%d expected", MaxAddItems)
	}
	for i, it := range items {
		if it.VariantID == "" || len(it.VariantID) > 64 {
			return clientErr(400, "request.invalid", "items[%d].variantId: required", i)
		}
		if it.Quantity < 1 || it.Quantity > MaxQuantity {
			return clientErr(400, "request.invalid", "items[%d].quantity: 1..%d expected", i, MaxQuantity)
		}
		if err := validServices(it.Services); err != nil {
			return err
		}
	}
	return nil
}

// ValidatePatch checks a line change.
func ValidatePatch(p Patch) error {
	if p.Quantity == nil && p.Services == nil {
		return clientErr(400, "request.invalid", "nothing to change: quantity or services expected")
	}
	if p.Quantity != nil && (*p.Quantity < 1 || *p.Quantity > MaxQuantity) {
		return clientErr(400, "request.invalid", "quantity: 1..%d expected", MaxQuantity)
	}
	if p.Services != nil {
		return validServices(*p.Services)
	}
	return nil
}

// ValidID reports whether s looks like a cart id issued by NewID.
func ValidID(s string) bool { return uuidRe.MatchString(s) }

// NewID returns a random UUID v4.
func NewID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}

// Owner says whose cart: a signed-in customer (UserID) or a guest (CartID from X-Cart-Id).
type Owner struct {
	CartID string
	UserID string
}

type Store struct{ pool *pgxpool.Pool }

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// find returns the id of the owner's cart, or "" when there is none. Locks it inside a transaction.
func find(ctx context.Context, q pgx.Tx, o Owner) (string, error) {
	var found string
	var err error
	switch {
	case o.UserID != "":
		err = q.QueryRow(ctx, "SELECT id::text FROM carts WHERE user_id = $1 FOR UPDATE", o.UserID).Scan(&found)
	case ValidID(o.CartID):
		err = q.QueryRow(ctx, "SELECT id::text FROM carts WHERE id = $1::uuid AND user_id IS NULL FOR UPDATE", o.CartID).
			Scan(&found)
	default:
		return "", nil
	}
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return found, err
}

func findOrCreate(ctx context.Context, tx pgx.Tx, o Owner) (string, error) {
	id, err := find(ctx, tx, o)
	if err != nil || id != "" {
		return id, err
	}
	id = NewID()
	var user any
	if o.UserID != "" {
		user = o.UserID
	}
	_, err = tx.Exec(ctx, "INSERT INTO carts (id, user_id) VALUES ($1::uuid, $2)", id, user)
	return id, err
}

// Get returns the cart; without one, an empty cart with a fresh id (not stored yet).
func (s *Store) Get(ctx context.Context, o Owner) (catalog.Obj, error) {
	var id string
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var err error
		id, err = find(ctx, tx, o)
		return err
	})
	if err != nil {
		return nil, err
	}
	if id == "" {
		return emptyView(NewID()), nil
	}
	return s.view(ctx, s.pool, id)
}

// Add adds quantities (summed with lines already in the cart, capped at MaxQuantity).
// A missing or unknown cart id creates a new cart; the caller must keep the returned id.
func (s *Store) Add(ctx context.Context, o Owner, items []Item) (catalog.Obj, error) {
	ids := make([]string, 0, len(items))
	for _, it := range items {
		ids = append(ids, it.VariantID)
	}
	known, err := s.knownVariants(ctx, ids)
	if err != nil {
		return nil, err
	}
	for _, v := range ids {
		if !known[v] {
			return nil, clientErr(404, "cart.variant_not_found", "variant not found: %s", v)
		}
	}
	var cartID string
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if cartID, err = findOrCreate(ctx, tx, o); err != nil {
			return err
		}
		for _, it := range items {
			if err := addLine(ctx, tx, cartID, it); err != nil {
				return err
			}
		}
		return checkAndTouch(ctx, tx, cartID)
	})
	if err != nil {
		return nil, err
	}
	return s.view(ctx, s.pool, cartID)
}

func addLine(ctx context.Context, tx pgx.Tx, cartID string, it Item) error {
	_, err := tx.Exec(ctx, `
		INSERT INTO cart_lines (cart_id, variant_id, quantity, services) VALUES ($1::uuid, $2, $3, $4)
		ON CONFLICT (cart_id, variant_id) DO UPDATE
		SET quantity = least(cart_lines.quantity + excluded.quantity, $5),
		    services = CASE WHEN cardinality(excluded.services) > 0 THEN excluded.services ELSE cart_lines.services END`,
		cartID, it.VariantID, it.Quantity, normServices(it.Services), MaxQuantity)
	return err
}

func checkAndTouch(ctx context.Context, tx pgx.Tx, cartID string) error {
	var n int
	if err := tx.QueryRow(ctx, "SELECT count(*) FROM cart_lines WHERE cart_id = $1::uuid", cartID).Scan(&n); err != nil {
		return err
	}
	if n > MaxLines {
		return clientErr(409, "cart.too_many_lines", "a cart holds at most %d different items", MaxLines)
	}
	_, err := tx.Exec(ctx, "UPDATE carts SET updated_at = now() WHERE id = $1::uuid", cartID)
	return err
}

// Update changes quantity or services of one line.
func (s *Store) Update(ctx context.Context, o Owner, variantID string, p Patch) (catalog.Obj, error) {
	var services []string
	if p.Services != nil {
		services = normServices(*p.Services)
	}
	var cartID string
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var err error
		if cartID, err = find(ctx, tx, o); err != nil {
			return err
		}
		if cartID == "" {
			return clientErr(404, "cart.not_found", "cart not found")
		}
		tag, err := tx.Exec(ctx, `
			UPDATE cart_lines SET quantity = coalesce($3, quantity), services = coalesce($4, services)
			WHERE cart_id = $1::uuid AND variant_id = $2`, cartID, variantID, p.Quantity, services)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return clientErr(404, "cart.line_not_found", "no such item in the cart")
		}
		return checkAndTouch(ctx, tx, cartID)
	})
	if err != nil {
		return nil, err
	}
	return s.view(ctx, s.pool, cartID)
}

// Remove deletes one line. Removing a line that is not there is not an error.
func (s *Store) Remove(ctx context.Context, o Owner, variantID string) (catalog.Obj, error) {
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		cartID, err := find(ctx, tx, o)
		if err != nil || cartID == "" {
			return err
		}
		_, err = tx.Exec(ctx, "DELETE FROM cart_lines WHERE cart_id = $1::uuid AND variant_id = $2", cartID, variantID)
		return err
	})
	if err != nil {
		return nil, err
	}
	return s.Get(ctx, o)
}

// Merge moves a guest cart into the customer's cart after login (quantities are summed).
// An unknown guest id is ignored: login never fails because of a cart.
func (s *Store) Merge(ctx context.Context, guestID, userID string) error {
	if !ValidID(guestID) || userID == "" {
		return nil
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		guest, err := find(ctx, tx, Owner{CartID: guestID})
		if err != nil || guest == "" {
			return err
		}
		target, err := find(ctx, tx, Owner{UserID: userID})
		if err != nil {
			return err
		}
		if target == "" { // no customer cart yet: the guest cart simply becomes it
			_, err = tx.Exec(ctx, "UPDATE carts SET user_id = $2, updated_at = now() WHERE id = $1::uuid", guest, userID)
			return err
		}
		if _, err := tx.Exec(ctx, `
			INSERT INTO cart_lines (cart_id, variant_id, quantity, services, added_at)
			SELECT $2::uuid, variant_id, quantity, services, added_at FROM cart_lines WHERE cart_id = $1::uuid
			ON CONFLICT (cart_id, variant_id) DO UPDATE
			SET quantity = least(cart_lines.quantity + excluded.quantity, $3)`, guest, target, MaxQuantity); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, "DELETE FROM carts WHERE id = $1::uuid", guest); err != nil {
			return err
		}
		// Over the line limit after a merge: keep the newest lines of the customer's cart.
		_, err = tx.Exec(ctx, `
			DELETE FROM cart_lines WHERE cart_id = $1::uuid AND variant_id IN (
				SELECT variant_id FROM cart_lines WHERE cart_id = $1::uuid ORDER BY added_at DESC OFFSET $2)`,
			target, MaxLines)
		return err
	})
}

func (s *Store) knownVariants(ctx context.Context, ids []string) (map[string]bool, error) {
	rows, err := s.pool.Query(ctx, "SELECT id FROM variants WHERE id = ANY($1::text[])", ids)
	if err != nil {
		return nil, err
	}
	out := map[string]bool{}
	var id string
	_, err = pgx.ForEachRow(rows, []any{&id}, func() error { out[id] = true; return nil })
	return out, err
}

type querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
}

func emptyView(id string) catalog.Obj {
	return catalog.Obj{
		{K: "id", V: id},
		{K: "lines", V: []catalog.Obj{}},
		{K: "estimate", V: money(0)},
		{K: "estimateNote", V: EstimateNote},
	}
}

func money(minor int64) catalog.Obj {
	return catalog.Obj{{K: "amountMinor", V: minor}, {K: "currency", V: "RUB"}}
}

type variantFacts struct {
	Price struct {
		Current struct {
			AmountMinor int64 `json:"amountMinor"`
		} `json:"current"`
	} `json:"price"`
	Stock struct {
		Level            string `json:"level"`
		Quantity         *int   `json:"quantity"`
		MaxOrderQuantity *int   `json:"maxOrderQuantity"`
	} `json:"stock"`
	Discontinued bool `json:"discontinued"`
}

// view builds the contract Cart: lines in the order they were added, with an estimate.
// Lines whose variant left the catalog are kept in the table but not shown (the contract needs a variant).
func (s *Store) view(ctx context.Context, q querier, id string) (catalog.Obj, error) {
	rows, err := q.Query(ctx, `
		SELECT v.doc, l.quantity, l.services FROM cart_lines l JOIN variants v ON v.id = l.variant_id
		WHERE l.cart_id = $1::uuid ORDER BY l.added_at, l.variant_id`, id)
	if err != nil {
		return nil, err
	}
	lines := []catalog.Obj{}
	var total int64
	var doc []byte
	var qty int
	var services []string
	_, err = pgx.ForEachRow(rows, []any{&doc, &qty, &services}, func() error {
		var f variantFacts
		if err := json.Unmarshal(doc, &f); err != nil {
			return fmt.Errorf("variant doc: %w", err)
		}
		lineTotal := f.Price.Current.AmountMinor * int64(qty)
		var problem any
		switch {
		case f.Discontinued:
			problem = "discontinued"
		case f.Stock.Level == "out_of_stock":
			problem = "out_of_stock"
		case f.Stock.Quantity != nil && *f.Stock.Quantity < qty,
			f.Stock.MaxOrderQuantity != nil && *f.Stock.MaxOrderQuantity < qty:
			problem = "not_enough_stock"
		}
		if problem == nil {
			total += lineTotal
		}
		svc := append([]string{}, services...)
		lines = append(lines, catalog.Obj{
			{K: "variant", V: catalog.CompactRaw(doc)},
			{K: "quantity", V: qty},
			{K: "services", V: svc},
			{K: "lineEstimate", V: money(lineTotal)},
			{K: "problem", V: problem},
		})
		return nil
	})
	if err != nil {
		return nil, err
	}
	return catalog.Obj{
		{K: "id", V: id},
		{K: "lines", V: lines},
		{K: "estimate", V: money(total)},
		{K: "estimateNote", V: EstimateNote},
	}, nil
}

// Line is a cart line for checkout: the variant and the quantity, with its shop id (0: not sold in the app).
type Line struct {
	CartID    string
	VariantID string
	Quantity  int
	ShopID    int
}

// CustomerLines returns the lines of a customer's cart in the order they were added.
func (s *Store) CustomerLines(ctx context.Context, userID string) ([]Line, error) {
	rows, err := s.pool.Query(ctx, `SELECT c.id::text, l.variant_id, l.quantity, coalesce(v.shop_product_id, 0)
		FROM carts c JOIN cart_lines l ON l.cart_id = c.id LEFT JOIN variants v ON v.id = l.variant_id
		WHERE c.user_id = $1 ORDER BY l.added_at, l.variant_id`, userID)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Line, error) {
		var l Line
		err := r.Scan(&l.CartID, &l.VariantID, &l.Quantity, &l.ShopID)
		return l, err
	})
}

// RemoveOrdered takes ordered quantities out of a customer's cart after an order is placed: a line
// added again meanwhile keeps the extra quantity.
func (s *Store) RemoveOrdered(ctx context.Context, userID string, ordered map[string]int) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		id, err := find(ctx, tx, Owner{UserID: userID})
		if err != nil || id == "" {
			return err
		}
		for v, q := range ordered {
			if _, err := tx.Exec(ctx, `DELETE FROM cart_lines WHERE cart_id = $1::uuid AND variant_id = $2 AND quantity <= $3`,
				id, v, q); err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `UPDATE cart_lines SET quantity = quantity - $3
				WHERE cart_id = $1::uuid AND variant_id = $2 AND quantity > $3`, id, v, q); err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, "UPDATE carts SET updated_at = now() WHERE id = $1::uuid", id)
		return err
	})
}
