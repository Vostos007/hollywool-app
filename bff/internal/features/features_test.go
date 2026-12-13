package features

import (
	"reflect"
	"testing"
)

func asMap(flags []Flag) map[string]bool {
	m := map[string]bool{}
	for _, f := range flags {
		m[f.Name] = f.On
	}
	return m
}

func TestDefaultsAllOff(t *testing.T) {
	flags, bad := Parse("")
	if len(bad) != 0 {
		t.Fatalf("bad: %v", bad)
	}
	if !reflect.DeepEqual(asMap(flags), Defaults) {
		t.Fatalf("got %v", asMap(flags))
	}
}

func TestOverrides(t *testing.T) {
	flags, bad := Parse(" checkout=on, dyeLot = TRUE ,knitAlongs=0, newThing=1 ")
	if len(bad) != 0 {
		t.Fatalf("bad: %v", bad)
	}
	want := map[string]bool{"checkout": true, "dyeLot": true, "knitAlongs": false, "stockAlerts": false, "newThing": true}
	if got := asMap(flags); !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v want %v", got, want)
	}
	for i := 1; i < len(flags); i++ {
		if flags[i-1].Name >= flags[i].Name {
			t.Fatalf("not sorted: %v", flags)
		}
	}
}

func TestMalformedSkipped(t *testing.T) {
	flags, bad := Parse("checkout=maybe,=on,dye-lot=on,9lives=on,stockAlerts,knitAlongs=on")
	if len(bad) != 5 {
		t.Fatalf("bad = %v", bad)
	}
	got := asMap(flags)
	if got["checkout"] || got["stockAlerts"] || !got["knitAlongs"] {
		t.Fatalf("got %v", got)
	}
}
