// Package config reads runtime settings from the environment (prefix HW_).
// Defaults are for a local stand only; real values live in the private repo.
package config

import (
	"net"
	"os"
	"strconv"
	"time"
)

type Config struct {
	Addr                string
	DatabaseURL         string
	ValkeyURL           string
	CacheTTLProduct     time.Duration
	CacheTTLList        time.Duration
	MinSupportedVersion string
	LatestVersion       string
	// Features overrides remote feature flags, e.g. "checkout=on,dyeLot=off" (see package features).
	Features   string
	DBMaxConns int32

	// Sign-in. Empty AuthSecret or shop module settings: /v1/auth/* answers 503.
	AuthSecret      string
	BitrixURL       string
	BitrixKeyID     string
	BitrixKeySecret string
	BitrixBasicAuth string // "user:password" of a test stand behind HTTP basic auth; empty in production

	// Checkout: shop delivery/pay system ids mapped to contract codes, e.g. "2=store_pickup".
	DeliveryServices    string
	PaymentKinds        string
	DefaultLocationCode string

	// ClientIPHeader is trusted for the client address (rate limits) only behind a proxy that sets it.
	ClientIPHeader string
}

func FromEnv() Config {
	return Config{
		Addr:                env("HW_ADDR", "127.0.0.1:8080"),
		DatabaseURL:         env("HW_DATABASE_URL", "postgresql://hw:hw@localhost:5432/hw"),
		ValkeyURL:           env("HW_VALKEY_URL", "valkey://localhost:6379/0"),
		CacheTTLProduct:     time.Duration(envInt("HW_CACHE_TTL_PRODUCT", 60)) * time.Second,
		CacheTTLList:        time.Duration(envInt("HW_CACHE_TTL_LIST", 30)) * time.Second,
		MinSupportedVersion: env("HW_MIN_SUPPORTED_VERSION", "0.1.0"),
		LatestVersion:       env("HW_LATEST_VERSION", "0.1.0"),
		Features:            os.Getenv("HW_FEATURES"),
		DBMaxConns:          int32(min(max(envInt("HW_DB_POOL_MAX", 20), 1), 1000)), //nolint:gosec // clamped to 1..1000
		AuthSecret:          os.Getenv("HW_AUTH_SECRET"),
		BitrixURL:           os.Getenv("HW_BITRIX_URL"),
		BitrixKeyID:         os.Getenv("HW_BITRIX_KEY_ID"),
		BitrixKeySecret:     os.Getenv("HW_BITRIX_KEY_SECRET"),
		ClientIPHeader:      os.Getenv("HW_CLIENT_IP_HEADER"),
		BitrixBasicAuth:     os.Getenv("HW_BITRIX_BASIC_AUTH"),
		DeliveryServices:    env("HW_DELIVERY_SERVICES", "2=store_pickup"),
		PaymentKinds:        os.Getenv("HW_PAYMENT_KINDS"),
		DefaultLocationCode: env("HW_DEFAULT_LOCATION_CODE", "0000103664"), // Saint Petersburg in the Bitrix location base
	}
}

// HealthAddr is the address the healthcheck command dials (wildcard listen -> loopback).
func (c Config) HealthAddr() string {
	host, port, err := net.SplitHostPort(c.Addr)
	if err != nil {
		return c.Addr
	}
	if host == "" || host == "0.0.0.0" || host == "::" {
		host = "127.0.0.1"
	}
	return net.JoinHostPort(host, port)
}

// AuthConfigured says whether sign-in can be turned on.
func (c Config) AuthConfigured() bool {
	return c.AuthSecret != "" && c.BitrixURL != "" && c.BitrixKeyID != "" && c.BitrixKeySecret != ""
}

func env(key, def string) string {
	if v, ok := os.LookupEnv(key); ok && v != "" {
		return v
	}
	return def
}

func envInt(key string, def int) int {
	if v, err := strconv.Atoi(os.Getenv(key)); err == nil {
		return v
	}
	return def
}
