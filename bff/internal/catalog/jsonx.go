package catalog

import (
	"bytes"
	"encoding/json"
)

// Obj is a JSON object that keeps key order, so responses match the contract examples byte for byte.
type Obj []KV

type KV struct {
	K string
	V any
}

func (o Obj) MarshalJSON() ([]byte, error) {
	var b bytes.Buffer
	b.WriteByte('{')
	for i, kv := range o {
		if i > 0 {
			b.WriteByte(',')
		}
		k, err := Marshal(kv.K)
		if err != nil {
			return nil, err
		}
		b.Write(k)
		b.WriteByte(':')
		v, err := Marshal(kv.V)
		if err != nil {
			return nil, err
		}
		b.Write(v)
	}
	b.WriteByte('}')
	return b.Bytes(), nil
}

// Marshal is compact JSON without HTML escaping (descriptions contain <p>).
func Marshal(v any) ([]byte, error) {
	var b bytes.Buffer
	enc := json.NewEncoder(&b)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	out := b.Bytes()
	return out[:len(out)-1], nil // Encode appends '\n'
}

// CompactRaw turns PostgreSQL jsonb text ("a": 1, "b": 2) into compact JSON.
func CompactRaw(src []byte) json.RawMessage {
	var b bytes.Buffer
	if err := json.Compact(&b, src); err != nil {
		return json.RawMessage(src)
	}
	return json.RawMessage(b.Bytes())
}
