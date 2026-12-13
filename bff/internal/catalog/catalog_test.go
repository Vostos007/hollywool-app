package catalog

import (
	"testing"
)

func TestMarshalKeepsUnicodeAndHTML(t *testing.T) {
	b, err := Marshal(Obj{{"b", "<p>Пряжа</p>"}, {"a", 1}})
	if err != nil {
		t.Fatal(err)
	}
	if string(b) != `{"b":"<p>Пряжа</p>","a":1}` {
		t.Fatalf("got %s", b)
	}
}

func TestCompactRaw(t *testing.T) {
	if got := string(CompactRaw([]byte(`{"a": [1, 2], "b": "x y"}`))); got != `{"a":[1,2],"b":"x y"}` {
		t.Fatalf("got %s", got)
	}
}

func TestCursorRoundTrip(t *testing.T) {
	for _, n := range []int{0, 1, 60, 100000} {
		got, err := DecodeCursor(EncodeCursor(n))
		if err != nil || got != n {
			t.Fatalf("%d -> %d, %v", n, got, err)
		}
	}
	for _, bad := range []string{"garbage!", EncodeCursor(-1), EncodeCursor(100001), "eDox"} {
		if _, err := DecodeCursor(bad); !IsBadRequest(err) {
			t.Fatalf("%q accepted", bad)
		}
	}
	if EncodeCursor(60) != "bzo2MA" {
		t.Fatal("cursor format changed: clients keep cursors between requests")
	}
}

func TestTokensAndNormalize(t *testing.T) {
	got := Tokens(Normalize("Пряжа «Облако», цвет №012!"))
	want := []string{"пряжа", "облако", "цвет", "012"}
	if len(got) != len(want) {
		t.Fatalf("got %v", got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("got %v", got)
		}
	}
}
