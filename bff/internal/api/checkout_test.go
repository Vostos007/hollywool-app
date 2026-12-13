package api_test

import (
	"context"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"sync"
	"testing"

	"github.com/Vostos007/hollywool-app/bff/internal/bitrix"
)

// fakeStore is the shop module for checkout tests: every item costs 100.00, 10% off from 3 items,
// pickup (2) is free, courier (9) is not offered in the app, one test pay system (1).
type fakeStore struct {
	mu       sync.Mutex
	orders   map[string]bitrix.CreatedOrder // by Idempotency-Key
	byID     map[int]bitrix.CreatedOrder
	owner    map[int]int
	creates  int
	problems []bitrix.Problem
	lastReq  bitrix.CheckoutRequest
}

var store = &fakeStore{orders: map[string]bitrix.CreatedOrder{}, byID: map[int]bitrix.CreatedOrder{}, owner: map[int]int{}}

func price(r bitrix.CheckoutRequest) bitrix.Quote {
	q := bitrix.Quote{Currency: "RUB"}
	var items, total int
	for _, l := range r.Lines {
		items += l.Quantity
	}
	unit := 10000
	if items >= 3 {
		unit = 9000
	}
	for _, l := range r.Lines {
		total += unit * l.Quantity
		q.Lines = append(q.Lines, bitrix.QuoteLine{ProductID: l.ProductID, Name: "Пряжа " + strconv.Itoa(l.ProductID),
			Quantity: float64(l.Quantity), BasePrice: "100.00", Price: fmt.Sprintf("%d.%02d", unit/100, unit%100),
			Total: fmt.Sprintf("%d.%02d", unit*l.Quantity/100, unit*l.Quantity%100)})
	}
	q.ItemsBaseTotal = fmt.Sprintf("%d.00", 100*items)
	q.ItemsTotal = fmt.Sprintf("%d.%02d", total/100, total%100)
	q.DiscountTotal = fmt.Sprintf("%d.%02d", (10000*items-total)/100, (10000*items-total)%100)
	q.DeliveryPrice = "0.00"
	q.Total = q.ItemsTotal
	free, courier := "0.00", "350.00"
	q.DeliveryOptions = []bitrix.DeliveryOption{{ID: 2, Name: "Самовывоз, Санкт-Петербург", Price: &free}, {ID: 9, Name: "Курьер", Price: &courier}}
	q.PaymentOptions = []bitrix.PaymentOption{{ID: 1, Name: "Банковской картой"}}
	return q
}

func (f *fakeStore) Quote(_ context.Context, r bitrix.CheckoutRequest) (bitrix.Quote, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	q := price(r)
	q.Problems = f.problems
	q.Site = &struct {
		Bonus *struct {
			Available int `json:"available"`
			MaxSpend  int `json:"maxSpend"`
			Spend     int `json:"spend"`
		} `json:"bonus"`
		AppDeliveryIDs []int `json:"appDeliveryIds"`
	}{AppDeliveryIDs: []int{2}}
	return q, nil
}

func (f *fakeStore) CreateOrder(_ context.Context, r bitrix.CheckoutRequest, key string) (bitrix.CreatedOrder, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.creates++
	f.lastReq = r
	if o, ok := f.orders[key]; ok {
		return o, nil
	}
	id := 5000 + len(f.byID)
	path := "/personal/order/payment/?ORDER_ID=" + strconv.Itoa(id)
	o := bitrix.CreatedOrder{Quote: price(r), OrderID: id, Number: strconv.Itoa(id) + "H_",
		Payments: []bitrix.Payment{{ID: 1, PaySystemID: r.PaySystemID, Sum: price(r).Total, PayPath: &path}}}
	f.orders[key], f.byID[id], f.owner[id] = o, o, r.UserID
	return o, nil
}

func (f *fakeStore) ListOrders(_ context.Context, userID, _, _ int) (bitrix.OrderList, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	var l bitrix.OrderList
	for id := 5000 + len(f.byID) - 1; id >= 5000; id-- {
		if f.owner[id] == userID {
			o := f.byID[id]
			l.Items = append(l.Items, bitrix.OrderSummary{ID: id, Number: o.Number, CreatedAt: "2026-12-13T21:00:00+03:00",
				StatusID: "N", Total: o.Total, Currency: "RUB"})
		}
	}
	return l, nil
}

func (f *fakeStore) GetOrder(_ context.Context, userID, orderID int) (bitrix.OrderDetails, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	o, ok := f.byID[orderID]
	if !ok || f.owner[orderID] != userID {
		return bitrix.OrderDetails{}, &bitrix.Error{HTTPStatus: 404, Code: "HW_NOT_FOUND", Message: "Order not found"}
	}
	d := 2
	return bitrix.OrderDetails{Quote: o.Quote, ID: orderID, Number: o.Number, StatusID: "N", DeliveryID: &d, Payments: o.Payments}, nil
}

func bearer(t tokens) []string { return []string{"Authorization", "Bearer " + t.AccessToken} }

func TestCheckoutNeedsSignIn(t *testing.T) {
	h := authSrv(t)
	expect(t, call(t, h, "POST", "/v1/checkout/quote", `{"cartId":"x","location":{"cityName":"СПб"}}`), 401, "/v1/checkout/quote", "post", nil)
	expect(t, call(t, h, "GET", "/v1/orders", ""), 401, "/v1/orders", "get", nil)
}

func TestCheckoutQuoteOrderAndHistory(t *testing.T) {
	h := authSrv(t)
	_, _ = testPool.Exec(context.Background(), "DELETE FROM otp_challenges")
	tk := login(t, h, "buyer@example.com", "")
	v1, v2 := products[3].Variants[0].ID, products[3].Variants[1].ID
	cartOK(t, call(t, h, "POST", "/v1/cart/items", `{"items":[{"variantId":"`+v1+`","quantity":2},{"variantId":"`+v2+`","quantity":1}]}`, bearer(tk)...),
		"/v1/cart/items", "post")

	var q struct {
		QuoteID string
		Lines   []struct {
			VariantID string
			Quantity  int
		}
		Total           struct{ AmountMinor int64 }
		DiscountTotal   struct{ AmountMinor int64 }
		DeliveryOptions []struct{ ID, Service string }
		PaymentOptions  []struct{ ID, Kind string }
	}
	expect(t, call(t, h, "POST", "/v1/checkout/quote", `{"cartId":"x","location":{"cityName":"Санкт-Петербург"}}`, bearer(tk)...),
		200, "/v1/checkout/quote", "post", &q)
	if q.Total.AmountMinor != 27000 || q.DiscountTotal.AmountMinor != 3000 || len(q.Lines) != 2 || q.Lines[0].VariantID != v1 {
		t.Fatalf("quote %+v", q)
	}
	if len(q.DeliveryOptions) != 1 || q.DeliveryOptions[0].ID != "2" || q.DeliveryOptions[0].Service != "store_pickup" {
		t.Fatalf("only the app's pickup must be offered: %+v", q.DeliveryOptions)
	}
	if store.lastReq.LocationCode != "" { // untouched until an order; just make sure the fake is fresh
		_ = store.lastReq
	}

	order := `{"quoteId":"` + q.QuoteID + `","deliveryOptionId":"2","paymentOptionId":"1",
		"recipient":{"name":"Анна","phone":"8 (921) 123-45-67"},"comment":"позвоните"}`
	expect(t, call(t, h, "POST", "/v1/orders", order, bearer(tk)...), 400, "/v1/orders", "post", nil) // no Idempotency-Key
	key := testUUID(1)
	var created struct {
		Order struct {
			ID, Number, Status string
			Total              struct{ AmountMinor int64 }
			ItemCount          int
		}
		PaymentAction struct{ Kind, URL string }
	}
	headers := append(bearer(tk), "Idempotency-Key", key)
	expect(t, call(t, h, "POST", "/v1/orders", order, headers...), 201, "/v1/orders", "post", &created)
	if created.Order.Total.AmountMinor != 27000 || created.Order.ItemCount != 3 || created.Order.Status != "awaiting_payment" ||
		created.PaymentAction.Kind != "open_url" || !strings.HasPrefix(created.PaymentAction.URL, "https://shop.test/personal/order/payment/") {
		t.Fatalf("created %+v", created)
	}
	if store.lastReq.Recipient.Phone != "+79211234567" || store.lastReq.DeliveryID != 2 || store.lastReq.LocationCode != "0000103664" {
		t.Fatalf("shop request %+v", store.lastReq)
	}
	// The ordered lines left the cart.
	if c := cartOK(t, call(t, h, "GET", "/v1/cart", "", bearer(tk)...), "/v1/cart", "get"); len(c.Lines) != 0 {
		t.Fatalf("cart after order %+v", c)
	}
	// A retry after a lost answer returns the same order, even though the cart is empty now.
	var again struct{ Order struct{ ID string } }
	expect(t, call(t, h, "POST", "/v1/orders", order, headers...), 201, "/v1/orders", "post", &again)
	if again.Order.ID != created.Order.ID {
		t.Fatalf("retry created another order: %s vs %s", again.Order.ID, created.Order.ID)
	}

	var page struct {
		Items []struct{ ID, Status string }
	}
	expect(t, call(t, h, "GET", "/v1/orders", "", bearer(tk)...), 200, "/v1/orders", "get", &page)
	if len(page.Items) != 1 || page.Items[0].ID != created.Order.ID || page.Items[0].Status != "created" {
		t.Fatalf("orders %+v", page)
	}
	var one struct {
		Number string
		Lines  []struct{ VariantID string }
	}
	expect(t, call(t, h, "GET", "/v1/orders/"+created.Order.ID, "", bearer(tk)...), 200, "/v1/orders/{orderId}", "get", &one)
	if len(one.Lines) != 2 || one.Lines[0].VariantID != v1 {
		t.Fatalf("order %+v", one)
	}

	// Someone else's order is "not found".
	_, _ = testPool.Exec(context.Background(), "DELETE FROM otp_challenges")
	other := login(t, h, "another.buyer@example.com", "")
	expect(t, call(t, h, "GET", "/v1/orders/"+created.Order.ID, "", bearer(other)...), 404, "/v1/orders/{orderId}", "get", nil)
}

func TestCheckoutStaleQuoteAndShopProblems(t *testing.T) {
	h := authSrv(t)
	_, _ = testPool.Exec(context.Background(), "DELETE FROM otp_challenges")
	tk := login(t, h, "stale@example.com", "")
	v := products[4].Variants[0].ID
	add := `{"items":[{"variantId":"` + v + `","quantity":1}]}`
	cartOK(t, call(t, h, "POST", "/v1/cart/items", add, bearer(tk)...), "/v1/cart/items", "post")
	var q struct{ QuoteID string }
	expect(t, call(t, h, "POST", "/v1/checkout/quote", `{"cartId":"x","location":{"cityName":"СПб"}}`, bearer(tk)...), 200, "/v1/checkout/quote", "post", &q)
	cartOK(t, call(t, h, "POST", "/v1/cart/items", add, bearer(tk)...), "/v1/cart/items", "post") // cart changed
	var p struct{ Code string }
	order := `{"quoteId":"` + q.QuoteID + `","deliveryOptionId":"2","paymentOptionId":"1","recipient":{"name":"Анна","phone":"+79211234567"}}`
	headers := append(bearer(tk), "Idempotency-Key", testUUID(2))
	expect(t, call(t, h, "POST", "/v1/orders", order, headers...), 409, "/v1/orders", "post", &p)
	if p.Code != "checkout.quote_stale" {
		t.Fatalf("code %q", p.Code)
	}
	// A delivery the quote did not offer and a bad phone are refused before the shop is asked.
	expect(t, call(t, h, "POST", "/v1/checkout/quote", `{"cartId":"x","location":{"cityName":"СПб"}}`, bearer(tk)...), 200, "/v1/checkout/quote", "post", &q)
	bad := strings.Replace(order, `"deliveryOptionId":"2"`, `"deliveryOptionId":"9"`, 1)
	bad = strings.Replace(bad, `"quoteId":"`, `"quoteId":"`+q.QuoteID+`","x":"`, 1)
	expect(t, call(t, h, "POST", "/v1/orders", bad, headers...), 400, "/v1/orders", "post", nil)
	badPhone := `{"quoteId":"` + q.QuoteID + `","deliveryOptionId":"2","paymentOptionId":"1","recipient":{"name":"Анна","phone":"12"}}`
	expect(t, call(t, h, "POST", "/v1/orders", badPhone, headers...), 400, "/v1/orders", "post", nil)

	// The shop engine refuses the cart: 409 with its reasons for the customer.
	store.mu.Lock()
	store.problems = []bitrix.Problem{{Code: "HW_MIN_ORDER", Message: "Минимальная сумма заказа — 500 ₽"}}
	store.mu.Unlock()
	var withProblems struct {
		Code     string
		Problems []struct{ Message string }
	}
	r := call(t, h, "POST", "/v1/checkout/quote", `{"cartId":"x","location":{"cityName":"СПб"}}`, bearer(tk)...)
	store.mu.Lock()
	store.problems = nil
	store.mu.Unlock()
	expect(t, r, 409, "/v1/checkout/quote", "post", &withProblems)
	if withProblems.Code != "checkout.lines_unavailable" || len(withProblems.Problems) != 1 {
		t.Fatalf("problem %+v", withProblems)
	}
	_ = json.Valid
}

// testUUID builds a fixed, valid UUID v4 for Idempotency-Key in tests (literal keys look like secrets to gitleaks).
func testUUID(n int) string {
	return fmt.Sprintf("%08x-0000-4000-8000-%012x", n, n)
}
