// Command bff is the Hollywool mobile API (backend for frontend).
//
//	bff serve              start the HTTP server (default)
//	bff seed <file.json>   replace the read model with a catalog fixture
//	bff healthcheck        exit 0 when the local server answers /healthz (for Docker)
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/Vostos007/hollywool-app/bff/internal/api"
	"github.com/Vostos007/hollywool-app/bff/internal/auth"
	"github.com/Vostos007/hollywool-app/bff/internal/bitrix"
	"github.com/Vostos007/hollywool-app/bff/internal/cache"
	"github.com/Vostos007/hollywool-app/bff/internal/catalog"
	"github.com/Vostos007/hollywool-app/bff/internal/checkout"
	"github.com/Vostos007/hollywool-app/bff/internal/config"
	"github.com/Vostos007/hollywool-app/bff/internal/db"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stderr, nil)))
	cmd := "serve"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	cfg := config.FromEnv()
	var err error
	switch cmd {
	case "serve":
		err = serve(cfg)
	case "seed":
		if len(os.Args) != 3 {
			err = errors.New("usage: bff seed <catalog.json>")
			break
		}
		err = seed(cfg, os.Args[2])
	case "healthcheck":
		err = healthcheck(cfg)
	default:
		err = fmt.Errorf("unknown command %q (serve | seed <file> | healthcheck)", cmd)
	}
	if err != nil {
		slog.Error("command failed", "cmd", cmd, "err", err)
		os.Exit(1)
	}
}

func serve(cfg config.Config) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	pool, err := db.Open(ctx, cfg.DatabaseURL, cfg.DBMaxConns)
	if err != nil {
		return err
	}
	defer pool.Close()
	if err := db.EnsureSchema(ctx, pool); err != nil {
		return err
	}
	c := cache.New(cfg.ValkeyURL)
	defer c.Close()

	app := api.New(cfg, pool, c)
	if cfg.AuthConfigured() {
		shop, err := bitrix.New(cfg.BitrixURL, cfg.BitrixKeyID, cfg.BitrixKeySecret)
		if err != nil {
			return err
		}
		shop.WithBasicAuth(cfg.BitrixBasicAuth)
		svc, err := auth.New(pool, cfg.AuthSecret, shop, shop, app.Carts())
		if err != nil {
			return err
		}
		deliveries, err := checkout.ParseIDMap(cfg.DeliveryServices)
		if err != nil {
			return fmt.Errorf("HW_DELIVERY_SERVICES: %w", err)
		}
		payments, err := checkout.ParseIDMap(cfg.PaymentKinds)
		if err != nil {
			return fmt.Errorf("HW_PAYMENT_KINDS: %w", err)
		}
		app.WithAuth(svc).WithCheckout(checkout.New(pool, shop, app.Carts(), checkout.Settings{
			ShopURL: shop.BaseURL(), DefaultLocationCode: cfg.DefaultLocationCode,
			DeliveryServices: deliveries, PaymentKinds: payments,
		}))
	} else {
		slog.Warn("sign-in is off: HW_AUTH_SECRET and HW_BITRIX_* are not all set")
	}

	srv := &http.Server{
		Addr:              cfg.Addr,
		Handler:           app.Handler(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}
	errc := make(chan error, 1)
	go func() { errc <- srv.ListenAndServe() }()
	slog.Info("listening", "addr", cfg.Addr)
	select {
	case err := <-errc:
		return err
	case <-ctx.Done():
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return srv.Shutdown(shutdown)
}

func seed(cfg config.Config, path string) error {
	ctx := context.Background()
	data, err := os.ReadFile(path) //nolint:gosec // path is an operator-given CLI argument
	if err != nil {
		return err
	}
	c, err := catalog.DecodeCatalog(data)
	if err != nil {
		return err
	}
	pool, err := db.Open(ctx, cfg.DatabaseURL, 2)
	if err != nil {
		return err
	}
	defer pool.Close()
	if err := db.EnsureSchema(ctx, pool); err != nil {
		return err
	}
	n, err := catalog.LoadCatalog(ctx, pool, c)
	if err != nil {
		return err
	}
	ch := cache.New(cfg.ValkeyURL)
	ch.InvalidateAll(ctx)
	ch.Close()
	slog.Info("catalog loaded", "products", n, "source", path)
	return nil
}

func healthcheck(cfg config.Config) error {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "http://"+cfg.HealthAddr()+"/healthz", nil)
	if err != nil {
		return err
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("healthz: %s", resp.Status)
	}
	return nil
}
