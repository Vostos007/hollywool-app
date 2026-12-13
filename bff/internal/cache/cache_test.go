package cache_test

import (
	"context"
	"os"
	"testing"
	"time"

	"github.com/Vostos007/hollywool-app/bff/internal/cache"
)

// A dead Valkey never breaks catalog reads.
func TestFailsOpenWhenValkeyIsDown(t *testing.T) {
	c := cache.New("valkey://127.0.0.1:1/0")
	defer c.Close()
	ctx := context.Background()
	calls := 0
	produce := func() ([]byte, error) { calls++; return []byte("{}"), nil }
	for range 2 {
		got, err := c.GetOrSet(ctx, "k", 10*time.Second, produce)
		if err != nil || string(got) != "{}" {
			t.Fatalf("got %q, %v", got, err)
		}
	}
	if calls != 2 {
		t.Fatalf("calls %d", calls)
	}
	if c.Ping(ctx) {
		t.Fatal("ping to a dead server succeeded")
	}
}

func TestHit(t *testing.T) {
	url := os.Getenv("HW_VALKEY_URL")
	if url == "" {
		url = "valkey://localhost:6379/0"
	}
	c := cache.New(url)
	defer c.Close()
	ctx := context.Background()
	c.InvalidateAll(ctx)
	calls := 0
	produce := func() ([]byte, error) { calls++; return []byte("[1]"), nil }
	for range 2 {
		if got, _ := c.GetOrSet(ctx, "hit-test", 10*time.Second, produce); string(got) != "[1]" {
			t.Fatalf("got %q", got)
		}
	}
	if calls != 1 {
		t.Fatalf("calls %d", calls)
	}
}
