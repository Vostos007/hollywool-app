package api

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"

	"github.com/Vostos007/hollywool-app/bff/internal/cart"
	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
)

const (
	cartHeader  = "X-Cart-Id"
	maxBodySize = 64 << 10
)

// readJSON decodes a small JSON body or answers 400.
func readJSON(w http.ResponseWriter, r *http.Request, dst any) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodySize))
	err := dec.Decode(dst)
	if err == nil {
		if err = dec.Decode(&struct{}{}); errors.Is(err, io.EOF) {
			return true
		}
		if err == nil {
			err = errors.New("a single JSON object expected")
		}
	}
	var tooBig *http.MaxBytesError
	if errors.As(err, &tooBig) {
		writeProblem(w, http.StatusRequestEntityTooLarge, "Request body too large", "", "request.too_large")
		return false
	}
	badRequest(w, "body: invalid JSON")
	return false
}

func (s *Server) writeCart(w http.ResponseWriter, r *http.Request, c catalog.Obj, err error) {
	if err != nil {
		if e, ok := cart.AsError(err); ok {
			writeProblem(w, e.Status, http.StatusText(e.Status), e.Msg, e.Code)
			return
		}
		fail(w, r, err)
		return
	}
	b, err := marshal(c)
	if err != nil {
		fail(w, r, err)
		return
	}
	w.Header().Set(cartHeader, c[0].V.(string))
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, b)
}

// cartOwner is the signed-in customer, else the guest cart from X-Cart-Id.
func cartOwner(r *http.Request) cart.Owner {
	if c, ok := customerFrom(r.Context()); ok {
		return cart.Owner{UserID: c.Subject}
	}
	return cart.Owner{CartID: r.Header.Get(cartHeader)}
}

func (s *Server) getCart(w http.ResponseWriter, r *http.Request) {
	if badSession(w, r) {
		return
	}
	c, err := s.carts.Get(r.Context(), cartOwner(r))
	s.writeCart(w, r, c, err)
}

func (s *Server) addCartItems(w http.ResponseWriter, r *http.Request) {
	if badSession(w, r) {
		return
	}
	var body struct {
		Items []cart.Item `json:"items"`
	}
	if !readJSON(w, r, &body) {
		return
	}
	if err := cart.ValidateItems(body.Items); err != nil {
		s.writeCart(w, r, nil, err)
		return
	}
	c, err := s.carts.Add(r.Context(), cartOwner(r), body.Items)
	s.writeCart(w, r, c, err)
}

func (s *Server) updateCartItem(w http.ResponseWriter, r *http.Request) {
	if badSession(w, r) {
		return
	}
	var p cart.Patch
	if !readJSON(w, r, &p) {
		return
	}
	if err := cart.ValidatePatch(p); err != nil {
		s.writeCart(w, r, nil, err)
		return
	}
	c, err := s.carts.Update(r.Context(), cartOwner(r), r.PathValue("variantId"), p)
	s.writeCart(w, r, c, err)
}

func (s *Server) removeCartItem(w http.ResponseWriter, r *http.Request) {
	if badSession(w, r) {
		return
	}
	c, err := s.carts.Remove(r.Context(), cartOwner(r), r.PathValue("variantId"))
	s.writeCart(w, r, c, err)
}
