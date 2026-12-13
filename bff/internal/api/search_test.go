package api_test

import (
	"net/http"
	"slices"
	"strings"
	"testing"
	"unicode"

	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
)

func search(t *testing.T, q string, extra ...string) page {
	t.Helper()
	var body page
	ok(t, get(t, "/v1/search", params(append([]string{"q", q, "limit", "60"}, extra...)...)), "/v1/search", &body)
	return body
}

func TestLayoutSwap(t *testing.T) {
	for in, want := range map[string]string{"ghz;f": "пряжа", "пряжа": "ghz;f", "12": ""} {
		if got := catalog.LayoutSwap(in); got != want {
			t.Errorf("LayoutSwap(%q) = %q, want %q", in, got, want)
		}
	}
	if got := catalog.Normalize("Ёлка "); got != "елка" {
		t.Errorf("Normalize = %q", got)
	}
}

func TestSearchByName(t *testing.T) {
	target := products[0]
	if got := search(t, target.Name); len(got.Items) == 0 || got.Items[0].ID != target.ID {
		t.Fatalf("first hit %v", ids(got))
	}
	words := strings.Fields(target.Name)
	if got := search(t, target.Brand+" "+words[len(words)-1]); !slices.Contains(ids(got), target.ID) {
		t.Fatal("brand + word: not found")
	}
}

func TestSearchByColorNumberWithProductWord(t *testing.T) {
	for _, p := range products {
		if len(p.Variants) <= 10 {
			continue
		}
		words := strings.Fields(p.Name)
		got := search(t, words[len(words)-1]+" "+p.Variants[3].Swatch.Number)
		if !slices.Contains(ids(got), p.ID) {
			t.Fatalf("%s not found by color number", p.ID)
		}
		return
	}
	t.Fatal("no product with a big palette")
}

func TestSearchByColorName(t *testing.T) {
	p := products[2]
	words := strings.Fields(p.Variants[0].Swatch.Label) // "07 Пыльный шафрановый"
	if got := search(t, words[len(words)-1]); !slices.Contains(ids(got), p.ID) {
		t.Fatal("not found by color name")
	}
}

func TestSearchWrongLayout(t *testing.T) {
	var word string
	for _, p := range products {
		for _, w := range strings.Fields(p.Name) {
			r := []rune(w)
			if word == "" && unicode.Is(unicode.Cyrillic, r[0]) && unicode.IsUpper(r[0]) && strings.IndexFunc(w, func(c rune) bool { return !unicode.IsLetter(c) }) < 0 {
				word = w
			}
		}
	}
	retyped := catalog.LayoutSwap(word)
	if retyped == "" {
		t.Fatalf("no layout swap for %q", word)
	}
	got := search(t, retyped)
	found := false
	for _, it := range got.Items {
		found = found || strings.Contains(strings.ToLower(it.Name), strings.ToLower(word))
	}
	if got.Total == 0 || !found {
		t.Fatalf("%q (%q) not found", retyped, word)
	}
}

func TestSearchRawSemicolon(t *testing.T) {
	// A client may send "ghz;f" without escaping ";": the query must still be read.
	r := get(t, "/v1/search?q=ghz;f&limit=5", nil)
	if r.status != http.StatusOK {
		t.Fatalf("status %d: %s", r.status, r.body)
	}
}

func TestSearchTypo(t *testing.T) {
	got := search(t, "Northwnd")
	if got.Total == 0 {
		t.Fatal("nothing found")
	}
	for _, it := range got.Items[:min(3, len(got.Items))] {
		if it.Brand != "Northwind Yarns" {
			t.Fatalf("hit %s %s", it.ID, it.Brand)
		}
	}
}

func TestSearchWithFilter(t *testing.T) {
	for _, it := range search(t, "спицы", "filter[brand]", "alpaka-lab").Items {
		if it.Brand != "Alpaka Lab" {
			t.Fatalf("brand %s", it.Brand)
		}
	}
}

func TestSearchNothing(t *testing.T) {
	if got := search(t, "zzzzqqqq"); got.Total != 0 || len(got.Items) != 0 {
		t.Fatalf("found %v", ids(got))
	}
}

func TestSuggest(t *testing.T) {
	var body struct {
		Items []struct {
			Kind string `json:"kind"`
		} `json:"items"`
	}
	ok(t, get(t, "/v1/search/suggest", params("q", "north")), "/v1/search/suggest", &body)
	for _, s := range body.Items {
		if s.Kind == "brand" {
			return
		}
	}
	t.Fatal("no brand suggestion")
}

func TestSearchRejectsEmpty(t *testing.T) {
	if r := get(t, "/v1/search", params("q", "")); r.status != http.StatusBadRequest {
		t.Fatalf("status %d", r.status)
	}
}
