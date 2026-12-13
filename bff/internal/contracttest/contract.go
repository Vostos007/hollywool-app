// Package contracttest validates JSON against contracts/mobile-api/openapi.yaml
// (OpenAPI 3.1 schemas are JSON Schema 2020-12). Used by tests only.
package contracttest

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"

	"github.com/santhosh-tekuri/jsonschema/v6"
	"go.yaml.in/yaml/v3"
)

const specURI = "urn:hollywool:mobile-api"

var (
	once     sync.Once
	spec     map[string]any
	compiler *jsonschema.Compiler
	loadErr  error
	mu       sync.Mutex
	compiled = map[string]*jsonschema.Schema{}
)

// SpecPath is the contract file, found relative to this source file.
func SpecPath() string {
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..", "..", "contracts", "mobile-api", "openapi.yaml")
}

func load() {
	raw, err := os.ReadFile(SpecPath())
	if err != nil {
		loadErr = err
		return
	}
	var y any
	if err := yaml.Unmarshal(raw, &y); err != nil {
		loadErr = err
		return
	}
	// YAML -> JSON -> jsonschema's own number representation.
	js, err := json.Marshal(y)
	if err != nil {
		loadErr = err
		return
	}
	doc, err := jsonschema.UnmarshalJSON(bytes.NewReader(js))
	if err != nil {
		loadErr = err
		return
	}
	if err := json.Unmarshal(js, &spec); err != nil {
		loadErr = err
		return
	}
	compiler = jsonschema.NewCompiler()
	compiler.DefaultDraft(jsonschema.Draft2020)
	if err := compiler.AddResource(specURI, doc); err != nil {
		loadErr = err
	}
}

func pointerEscape(s string) string {
	return strings.NewReplacer("~", "~0", "/", "~1").Replace(s)
}

func get(m any, path ...string) (any, error) {
	for _, p := range path {
		mm, ok := m.(map[string]any)
		if !ok {
			return nil, fmt.Errorf("no %q in spec", p)
		}
		m, ok = mm[p]
		if !ok {
			return nil, fmt.Errorf("no %q in spec", p)
		}
	}
	return m, nil
}

// schemaLocation finds the response schema of an operation, following a $ref to components/responses.
func schemaLocation(path, method, status string) (string, error) {
	resp, err := get(spec, "paths", path, method, "responses", status)
	if err != nil {
		return "", err
	}
	loc := "#/paths/" + pointerEscape(path) + "/" + method + "/responses/" + status
	if ref, ok := resp.(map[string]any)["$ref"].(string); ok {
		name := ref[strings.LastIndex(ref, "/")+1:]
		if resp, err = get(spec, "components", "responses", name); err != nil {
			return "", err
		}
		loc = "#/components/responses/" + pointerEscape(name)
	}
	for _, media := range []string{"application/json", "application/problem+json"} {
		if _, err := get(resp, "content", media, "schema"); err == nil {
			return loc + "/content/" + pointerEscape(media) + "/schema", nil
		}
	}
	return "", fmt.Errorf("no JSON schema for %s %s %s", method, path, status)
}

func compile(loc string) (*jsonschema.Schema, error) {
	mu.Lock()
	defer mu.Unlock()
	if s, ok := compiled[loc]; ok {
		return s, nil
	}
	s, err := compiler.Compile(specURI + loc)
	if err != nil {
		return nil, err
	}
	compiled[loc] = s
	return s, nil
}

func validate(loc string, body []byte) error {
	inst, err := jsonschema.UnmarshalJSON(bytes.NewReader(body))
	if err != nil {
		return err
	}
	s, err := compile(loc)
	if err != nil {
		return err
	}
	return s.Validate(inst)
}

// ValidateResponse checks a response body against the contract for path/method/status.
func ValidateResponse(path, method, status string, body []byte) error {
	once.Do(load)
	if loadErr != nil {
		return loadErr
	}
	loc, err := schemaLocation(path, method, status)
	if err != nil {
		return err
	}
	return validate(loc, body)
}

// ValidateSchema checks a document against #/components/schemas/<name>.
func ValidateSchema(name string, body []byte) error {
	once.Do(load)
	if loadErr != nil {
		return loadErr
	}
	return validate("#/components/schemas/"+pointerEscape(name), body)
}
