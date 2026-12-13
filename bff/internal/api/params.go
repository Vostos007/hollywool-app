package api

import (
	"fmt"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"
)

// params reads query parameters with the same rules as the contract: the last value wins.
type params struct {
	q     url.Values
	order []string
	err   error
}

func newParams(rawQuery string) (*params, error) {
	q, order, err := parseQuery(rawQuery)
	if err != nil {
		return nil, err
	}
	return &params{q: q, order: order}, nil
}

func (p *params) fail(name, msg string) {
	if p.err == nil {
		p.err = fmt.Errorf("query.%s: %s", name, msg)
	}
}

func (p *params) raw(name string) (string, bool) {
	vs, ok := p.q[name]
	if !ok || len(vs) == 0 {
		return "", false
	}
	return vs[len(vs)-1], true
}

func (p *params) str(name string, required bool, minLen, maxLen int, re *regexp.Regexp, def string) string {
	v, ok := p.raw(name)
	if !ok {
		if required {
			p.fail(name, "field required")
		}
		return def
	}
	n := utf8.RuneCountInString(v)
	switch {
	case n < minLen:
		p.fail(name, fmt.Sprintf("string should have at least %d character(s)", minLen))
	case maxLen > 0 && n > maxLen:
		p.fail(name, fmt.Sprintf("string should have at most %d characters", maxLen))
	case re != nil && !re.MatchString(v):
		p.fail(name, "string does not match pattern "+re.String())
	}
	return v
}

func (p *params) intRange(name string, lo, hi, def int) int {
	v, ok := p.raw(name)
	if !ok {
		return def
	}
	n, err := strconv.Atoi(strings.TrimSpace(v))
	if err != nil {
		p.fail(name, "input should be a valid integer")
		return def
	}
	if n < lo || n > hi {
		p.fail(name, fmt.Sprintf("input should be between %d and %d", lo, hi))
		return def
	}
	return n
}

func (p *params) boolean(name string) bool {
	v, ok := p.raw(name)
	if !ok {
		return false
	}
	switch strings.ToLower(v) {
	case "1", "true", "t", "yes", "y", "on":
		return true
	case "0", "false", "f", "no", "n", "off":
		return false
	}
	p.fail(name, "input should be a valid boolean")
	return false
}

// parseQuery splits the raw query on "&" only. net/url rejects ";" and would drop the whole query,
// but a user may type "ghz;f" (Russian "пряжа" in the wrong layout) and the client may not escape it.
// Keys are returned in first-seen order.
func parseQuery(raw string) (url.Values, []string, error) {
	q := url.Values{}
	order := []string{}
	for part := range strings.SplitSeq(raw, "&") {
		if part == "" {
			continue
		}
		k, v, _ := strings.Cut(part, "=")
		key, err := url.QueryUnescape(k)
		if err != nil {
			return nil, nil, fmt.Errorf("query: invalid escape in %q", k)
		}
		val, err := url.QueryUnescape(v)
		if err != nil {
			return nil, nil, fmt.Errorf("query.%s: invalid escape", key)
		}
		if _, seen := q[key]; !seen {
			order = append(order, key)
		}
		q[key] = append(q[key], val)
	}
	return q, order, nil
}

var filterParamRe = regexp.MustCompile(`^filter\[([^\]]{1,32})\]$`)

// filters collects filter[code]=a,b parameters in first-seen order (repeats are joined).
func (p *params) filters() ([]string, map[string]string) {
	codes := []string{}
	raw := map[string]string{}
	for _, key := range p.order {
		m := filterParamRe.FindStringSubmatch(key)
		if m == nil {
			continue
		}
		vals := []string{}
		for _, v := range p.q[key] {
			if v != "" {
				vals = append(vals, v)
			}
		}
		if prev, seen := raw[m[1]]; seen {
			if prev != "" {
				vals = append([]string{prev}, vals...)
			}
		} else {
			codes = append(codes, m[1])
		}
		raw[m[1]] = strings.Join(vals, ",")
	}
	return codes, raw
}
