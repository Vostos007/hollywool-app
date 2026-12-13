// Package features holds the remote feature flags served by GET /v1/config.
//
// Flags are the kill switch of the app: a risky feature ships behind a flag that is off,
// gets switched on for everyone by changing HW_FEATURES and restarting the BFF,
// and is switched off the same way if it misbehaves. No app build needed.
package features

import (
	"sort"
	"strings"
)

// Defaults are the flags every app version knows. Everything is off until turned on in HW_FEATURES.
var Defaults = map[string]bool{
	"stockAlerts": false,
	"dyeLot":      false,
	"knitAlongs":  false,
	"checkout":    false,
}

// Flag is one name/value pair; Flags keeps a stable order for the JSON answer.
type Flag struct {
	Name string
	On   bool
}

// Parse applies an override spec such as "checkout=on, dyeLot=off" to the defaults.
// Values: on/off, true/false, 1/0. Unknown names are allowed (a new flag for a new app version).
// Malformed entries are skipped and returned in bad so the caller can log them.
func Parse(spec string) (flags []Flag, bad []string) {
	m := make(map[string]bool, len(Defaults))
	for k, v := range Defaults {
		m[k] = v
	}
	for _, part := range strings.Split(spec, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		name, val, found := strings.Cut(part, "=")
		name = strings.TrimSpace(name)
		on, valid := parseBool(strings.TrimSpace(val))
		if !found || !valid || !validName(name) {
			bad = append(bad, part)
			continue
		}
		m[name] = on
	}
	flags = make([]Flag, 0, len(m))
	for k, v := range m {
		flags = append(flags, Flag{Name: k, On: v})
	}
	sort.Slice(flags, func(i, j int) bool { return flags[i].Name < flags[j].Name })
	return flags, bad
}

func parseBool(s string) (on, ok bool) {
	switch strings.ToLower(s) {
	case "on", "true", "1":
		return true, true
	case "off", "false", "0":
		return false, true
	}
	return false, false
}

// validName: camelCase ASCII identifiers, as in the contract examples.
func validName(s string) bool {
	if s == "" || len(s) > 64 {
		return false
	}
	for i, r := range s {
		switch {
		case r >= 'a' && r <= 'z', r >= 'A' && r <= 'Z':
		case r >= '0' && r <= '9' && i > 0:
		default:
			return false
		}
	}
	return true
}
