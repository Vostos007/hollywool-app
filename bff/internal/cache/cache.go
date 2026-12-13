// Package cache keeps ready JSON responses in Valkey. It fails open: if Valkey is down,
// requests go to PostgreSQL and the client reconnects in the background on later calls.
package cache

import (
	"context"
	"log/slog"
	"sync"
	"time"

	"github.com/valkey-io/valkey-go"
)

const prefix = "hw:bff:v1:"

type Cache struct {
	url string

	mu        sync.Mutex
	client    valkey.Client
	nextRetry time.Time
}

func New(url string) *Cache {
	c := &Cache{url: url}
	c.get() // connect eagerly if possible, never fail
	return c
}

func (c *Cache) get() valkey.Client {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.client != nil || c.url == "" || time.Now().Before(c.nextRetry) {
		return c.client
	}
	opt, err := valkey.ParseURL(c.url)
	if err != nil {
		slog.Warn("cache: bad url", "err", err)
		c.url = ""
		return nil
	}
	opt.Dialer.Timeout = 200 * time.Millisecond
	opt.ConnWriteTimeout = 500 * time.Millisecond
	opt.DisableCache = true // client-side caching not needed: values are short-lived responses
	client, err := valkey.NewClient(opt)
	if err != nil {
		slog.Warn("cache: unavailable, serving from database", "err", err)
		c.nextRetry = time.Now().Add(5 * time.Second)
		return nil
	}
	c.client = client
	return client
}

// GetOrSet returns the cached value or calls produce and stores its result. A nil result is not cached.
func (c *Cache) GetOrSet(ctx context.Context, key string, ttl time.Duration, produce func() ([]byte, error)) ([]byte, error) {
	full := prefix + key
	if cl := c.get(); cl != nil {
		qctx, cancel := context.WithTimeout(ctx, 300*time.Millisecond)
		b, err := cl.Do(qctx, cl.B().Get().Key(full).Build()).AsBytes()
		cancel()
		if err == nil {
			return b, nil
		}
		if !valkey.IsValkeyNil(err) {
			slog.Warn("cache get failed", "err", err)
		}
	}
	v, err := produce()
	if err != nil || v == nil {
		return v, err
	}
	if cl := c.get(); cl != nil {
		qctx, cancel := context.WithTimeout(ctx, 300*time.Millisecond)
		if err := cl.Do(qctx, cl.B().Set().Key(full).Value(valkey.BinaryString(v)).Ex(ttl).Build()).Error(); err != nil {
			slog.Warn("cache set failed", "err", err)
		}
		cancel()
	}
	return v, nil
}

// InvalidateAll drops every cached response (after a catalog reload).
func (c *Cache) InvalidateAll(ctx context.Context) {
	cl := c.get()
	if cl == nil {
		return
	}
	var cursor uint64
	for {
		e, err := cl.Do(ctx, cl.B().Scan().Cursor(cursor).Match(prefix+"*").Count(500).Build()).AsScanEntry()
		if err != nil {
			slog.Warn("cache invalidate failed", "err", err)
			return
		}
		if len(e.Elements) > 0 {
			_ = cl.Do(ctx, cl.B().Del().Key(e.Elements...).Build()).Error()
		}
		if e.Cursor == 0 {
			return
		}
		cursor = e.Cursor
	}
}

func (c *Cache) Ping(ctx context.Context) bool {
	cl := c.get()
	if cl == nil {
		return false
	}
	qctx, cancel := context.WithTimeout(ctx, 300*time.Millisecond)
	defer cancel()
	return cl.Do(qctx, cl.B().Ping().Build()).Error() == nil
}

func (c *Cache) Close() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.client != nil {
		c.client.Close()
		c.client = nil
	}
}
