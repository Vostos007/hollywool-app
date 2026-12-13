package checkout

import "testing"

func TestMinorMoney(t *testing.T) {
	for in, want := range map[string]int64{"0.00": 0, "123.45": 12345, "1358": 135800, " 9.9 ": 990, "-10.50": -1050} {
		if got, err := minor(in); err != nil || got != want {
			t.Errorf("minor(%q) = %d, %v; want %d", in, got, err, want)
		}
	}
	for _, bad := range []string{"", "abc", "1.005", "1e400x"} {
		if _, err := minor(bad); err == nil {
			t.Errorf("minor(%q) accepted", bad)
		}
	}
}

func TestNormalizePhone(t *testing.T) {
	ok := map[string]string{
		"8 (921) 123-45-67": "+79211234567",
		"+7 921 123 45 67":  "+79211234567",
		"9211234567":        "+79211234567",
		"79211234567":       "+79211234567",
		"+375291234567":     "+375291234567",
	}
	for in, want := range ok {
		if got, valid := NormalizePhone(in); !valid || got != want {
			t.Errorf("NormalizePhone(%q) = %q, %v; want %q", in, got, valid, want)
		}
	}
	for _, bad := range []string{"", "12", "+7 921 abc 45 67", "+1234567890123456789"} {
		if got, valid := NormalizePhone(bad); valid {
			t.Errorf("NormalizePhone(%q) accepted as %q", bad, got)
		}
	}
}

func TestParseIDMap(t *testing.T) {
	m, err := ParseIDMap(" 2=store_pickup, 5 = cdek_pickup ,")
	if err != nil || m[2] != "store_pickup" || m[5] != "cdek_pickup" || len(m) != 2 {
		t.Fatalf("%v %v", m, err)
	}
	for _, bad := range []string{"x=y", "2", "0=a", "3="} {
		if _, err := ParseIDMap(bad); err == nil {
			t.Errorf("ParseIDMap(%q) accepted", bad)
		}
	}
}
