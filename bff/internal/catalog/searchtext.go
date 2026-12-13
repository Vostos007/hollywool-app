package catalog

import (
	"regexp"
	"strings"
)

// Query normalization: case, ё, wrong keyboard layout ("ghz;f" -> "пряжа").

const (
	layoutEN = "`qwertyuiop[]asdfghjkl;'zxcvbnm,./"
	layoutRU = "ёйцукенгшщзхъфывапролджэячсмитьбю."
)

var (
	enToRU   = buildMap(layoutEN, layoutRU)
	ruToEN   = buildMap(layoutRU, layoutEN)
	tokenRE  = regexp.MustCompile(`[0-9a-zа-я]+`)
	yoFolder = strings.NewReplacer("ё", "е")
)

func buildMap(from, to string) map[rune]rune {
	f, t := []rune(from), []rune(to)
	m := make(map[rune]rune, len(f))
	for i, r := range f {
		m[r] = t[i] // later duplicates win, like Python str.maketrans
	}
	return m
}

func Normalize(s string) string {
	return strings.TrimSpace(yoFolder.Replace(strings.ToLower(s)))
}

func Tokens(s string) []string {
	return tokenRE.FindAllString(Normalize(s), -1)
}

// LayoutSwap returns the query retyped in the other layout, or "" if that changes nothing useful.
func LayoutSwap(s string) string {
	low := strings.ToLower(s)
	latin, cyr := 0, 0
	for _, r := range low {
		switch {
		case r >= 'a' && r <= 'z':
			latin++
		case (r >= 'а' && r <= 'я') || r == 'ё':
			cyr++
		}
	}
	var m map[rune]rune
	switch {
	case latin > 0 && cyr == 0:
		m = enToRU
	case cyr > 0 && latin == 0:
		m = ruToEN
	default:
		return ""
	}
	swapped := strings.Map(func(r rune) rune {
		if t, ok := m[r]; ok {
			return t
		}
		return r
	}, low)
	if swapped == low {
		return ""
	}
	return Normalize(swapped)
}
