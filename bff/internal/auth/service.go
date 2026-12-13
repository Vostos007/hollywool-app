// Package auth: login by a one-time e-mail code, access tokens (JWT) and rotating refresh tokens.
// The shop account is found or created by the shop module only after the e-mail is verified.
package auth

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"net/mail"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/Vostos007/hollywool-app/bff/internal/bitrix"
	"github.com/Vostos007/hollywool-app/bff/internal/cart"
)

const (
	CodeLength     = 6
	CodeTTL        = 10 * time.Minute
	ResendAfter    = 60 * time.Second
	MaxAttempts    = 5
	MaxPerEmail    = 5  // codes per e-mail per hour
	MaxPerIP       = 30 // codes per client address per hour
	AccessTTL      = 15 * time.Minute
	RefreshTTL     = 60 * 24 * time.Hour
	MinSecretBytes = 32
)

// Mailer sends the code. In production: the shop module (site's own mail).
type Mailer interface {
	SendLoginCode(ctx context.Context, email, code string, ttl time.Duration) error
}

// Directory finds or creates the shop account for a verified e-mail.
type Directory interface {
	ResolveUser(ctx context.Context, email string) (bitrix.ResolvedUser, error)
}

// Error is a client error with a stable code; RetryAfter is set for rate limits.
type Error struct {
	Status     int
	Code       string
	Msg        string
	RetryAfter time.Duration
}

func (e *Error) Error() string { return e.Msg }

func AsError(err error) (*Error, bool) {
	var e *Error
	ok := errors.As(err, &e)
	return e, ok
}

func clientErr(status int, code, msg string) error {
	return &Error{Status: status, Code: code, Msg: msg}
}

type Service struct {
	pool   *pgxpool.Pool
	secret []byte
	mailer Mailer
	dir    Directory
	carts  *cart.Store
	now    func() time.Time
}

func New(pool *pgxpool.Pool, secret string, mailer Mailer, dir Directory, carts *cart.Store) (*Service, error) {
	if len(secret) < MinSecretBytes {
		return nil, fmt.Errorf("auth: secret of at least %d bytes required", MinSecretBytes)
	}
	return &Service{pool: pool, secret: []byte(secret), mailer: mailer, dir: dir, carts: carts, now: time.Now}, nil
}

// NormalizeEmail lower-cases and checks an address; only plain addresses are accepted.
func NormalizeEmail(s string) (string, error) {
	s = strings.ToLower(strings.TrimSpace(s))
	if len(s) > 254 || strings.ContainsAny(s, " <>\"") {
		return "", clientErr(400, "auth.email_invalid", "invalid e-mail")
	}
	a, err := mail.ParseAddress(s)
	if err != nil || a.Address != s || !strings.Contains(s[strings.LastIndex(s, "@")+1:], ".") {
		return "", clientErr(400, "auth.email_invalid", "invalid e-mail")
	}
	return s, nil
}

func randomCode() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1_000_000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", n.Int64()), nil
}

func (s *Service) codeHash(challengeID, code string) []byte {
	m := hmac.New(sha256.New, s.secret)
	m.Write([]byte("otp\x00" + challengeID + "\x00" + code))
	return m.Sum(nil)
}

type Challenge struct {
	ID          string
	ResendAfter time.Duration
	CodeLength  int
}

// RequestCode creates a challenge and mails the code. Rate limits: one code per minute and
// MaxPerEmail per hour for an address, MaxPerIP per hour for a client.
func (s *Service) RequestCode(ctx context.Context, rawEmail, clientIP string) (Challenge, error) {
	email, err := NormalizeEmail(rawEmail)
	if err != nil {
		return Challenge{}, err
	}
	code, err := randomCode()
	if err != nil {
		return Challenge{}, err
	}
	id := cart.NewID()
	// Limits are checked and the challenge inserted in one transaction holding locks on the address
	// and the client (always in this order), so parallel requests cannot all pass the same counts.
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended('otp-email:' || $1, 0)),
			pg_advisory_xact_lock(hashtextextended('otp-ip:' || $2, 0))`, email, clientIP); err != nil {
			return err
		}
		var lastAgo *float64
		var perEmail, perIP int
		if err := tx.QueryRow(ctx, `
			SELECT (SELECT extract(epoch FROM clock_timestamp() - max(created_at)) FROM otp_challenges WHERE email = $1),
			       (SELECT count(*) FROM otp_challenges WHERE email = $1 AND created_at > clock_timestamp() - interval '1 hour'),
			       (SELECT count(*) FROM otp_challenges WHERE client_ip = $2 AND created_at > clock_timestamp() - interval '1 hour')`,
			email, clientIP).Scan(&lastAgo, &perEmail, &perIP); err != nil {
			return err
		}
		if lastAgo != nil && *lastAgo < ResendAfter.Seconds() {
			wait := ResendAfter - time.Duration(max(*lastAgo, 0)*float64(time.Second))
			return &Error{Status: 429, Code: "auth.too_soon", Msg: "a code was sent less than a minute ago", RetryAfter: wait}
		}
		if perEmail >= MaxPerEmail || perIP >= MaxPerIP {
			return &Error{Status: 429, Code: "auth.too_many_codes", Msg: "too many codes, try again later", RetryAfter: time.Hour}
		}
		_, err := tx.Exec(ctx, `INSERT INTO otp_challenges (id, email, code_hash, client_ip, created_at, expires_at)
			VALUES ($1::uuid, $2, $3, $4, clock_timestamp(), clock_timestamp() + $5::interval)`,
			id, email, s.codeHash(id, code), clientIP, fmt.Sprintf("%d seconds", int(CodeTTL.Seconds())))
		return err
	})
	if err != nil {
		return Challenge{}, err
	}
	if err := s.mailer.SendLoginCode(ctx, email, code, CodeTTL); err != nil {
		slog.Error("login code not sent", "err", err)
		_, _ = s.pool.Exec(context.WithoutCancel(ctx), "DELETE FROM otp_challenges WHERE id = $1::uuid", id)
		return Challenge{}, clientErr(502, "auth.mail_failed", "could not send the code, try again later")
	}
	return Challenge{ID: id, ResendAfter: ResendAfter, CodeLength: CodeLength}, nil
}

type Tokens struct {
	Access        string
	Refresh       string
	ExpiresIn     time.Duration
	IsNewCustomer bool
	CustomerID    string
}

// Verify checks the code, links the shop account, merges the guest cart and issues tokens.
func (s *Service) Verify(ctx context.Context, challengeID, code, guestCartID string) (Tokens, error) {
	invalid := clientErr(401, "auth.code_invalid", "wrong or expired code")
	if !cart.ValidID(challengeID) || len(code) != CodeLength {
		return Tokens{}, invalid
	}
	var email string
	wrong := false // set inside the transaction, which must commit the attempt counter
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var hash []byte
		var attempts int
		var expired, used bool
		err := tx.QueryRow(ctx, `SELECT email, code_hash, attempts, expires_at <= now(), used_at IS NOT NULL
			FROM otp_challenges WHERE id = $1::uuid FOR UPDATE`, challengeID).
			Scan(&email, &hash, &attempts, &expired, &used)
		if errors.Is(err, pgx.ErrNoRows) {
			return invalid
		}
		if err != nil {
			return err
		}
		if expired || used {
			return clientErr(401, "auth.code_expired", "the code has expired, request a new one")
		}
		if attempts >= MaxAttempts {
			return clientErr(401, "auth.too_many_attempts", "too many wrong codes, request a new one")
		}
		if !hmac.Equal(hash, s.codeHash(challengeID, code)) {
			wrong = true
			_, err := tx.Exec(ctx, "UPDATE otp_challenges SET attempts = attempts + 1 WHERE id = $1::uuid", challengeID)
			return err
		}
		_, err = tx.Exec(ctx, "UPDATE otp_challenges SET used_at = now() WHERE id = $1::uuid", challengeID)
		return err
	})
	if err != nil {
		return Tokens{}, err
	}
	if wrong {
		return Tokens{}, invalid
	}

	shop, err := s.dir.ResolveUser(ctx, email)
	if err != nil {
		if e, ok := bitrix.AsError(err); ok && e.HTTPStatus == 403 {
			return Tokens{}, clientErr(403, "auth.account_unavailable", "this account cannot sign in to the app")
		}
		return Tokens{}, fmt.Errorf("resolve shop account: %w", err)
	}
	var customerID string
	if err := s.pool.QueryRow(ctx, `
		INSERT INTO customers (id, email, shop_user_id) VALUES ($1::uuid, $2, $3)
		ON CONFLICT (email) DO UPDATE SET shop_user_id = excluded.shop_user_id
		RETURNING id::text`, cart.NewID(), email, shop.UserID).Scan(&customerID); err != nil {
		return Tokens{}, err
	}
	if err := s.carts.Merge(ctx, guestCartID, customerID); err != nil {
		slog.Warn("guest cart not merged", "err", err) // login still succeeds
	}
	t, err := s.newSession(ctx, s.pool, customerID, cart.NewID())
	if err != nil {
		return Tokens{}, err
	}
	t.IsNewCustomer = shop.Created // a new shop account, not just the first app login
	return t, nil
}

func randomToken() (string, error) {
	var b [32]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b[:]), nil
}

func refreshHash(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

// execer is a pool or a transaction.
type execer interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
}

func (s *Service) newSession(ctx context.Context, q execer, customerID, family string) (Tokens, error) {
	refresh, err := randomToken()
	if err != nil {
		return Tokens{}, err
	}
	sid := cart.NewID()
	if _, err := q.Exec(ctx, `INSERT INTO sessions (id, family, customer_id, refresh_hash, expires_at)
		VALUES ($1::uuid, $2::uuid, $3::uuid, $4, now() + $5::interval)`,
		sid, family, customerID, refreshHash(refresh), fmt.Sprintf("%d seconds", int(RefreshTTL.Seconds()))); err != nil {
		return Tokens{}, err
	}
	now := s.now()
	access, err := signJWT(s.secret, Claims{
		Subject: customerID, SessionID: sid, Issuer: issuer,
		IssuedAt: now.Unix(), ExpiresAt: now.Add(AccessTTL).Unix(),
	})
	if err != nil {
		return Tokens{}, err
	}
	return Tokens{Access: access, Refresh: refresh, ExpiresIn: AccessTTL, CustomerID: customerID}, nil
}

// lockFamily serializes every change of one session family (refresh, reuse revocation, logout)
// until the transaction ends. Without it a logout could slip between a refresh's rotation and the
// insert of its new session, and that new session would outlive the logout.
func lockFamily(ctx context.Context, tx pgx.Tx, family string) error {
	_, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(hashtextextended('session-family:' || $1, 0))", family)
	return err
}

// Refresh rotates a refresh token. Presenting an already rotated token revokes the whole family:
// someone else may hold a copy. Rotation and the new session commit together under the family lock.
func (s *Service) Refresh(ctx context.Context, token string) (Tokens, error) {
	invalid := clientErr(401, "auth.session_invalid", "session expired, sign in again")
	if token == "" || len(token) > 128 {
		return Tokens{}, invalid
	}
	var family string
	err := s.pool.QueryRow(ctx, "SELECT family::text FROM sessions WHERE refresh_hash = $1", refreshHash(token)).Scan(&family)
	if errors.Is(err, pgx.ErrNoRows) {
		return Tokens{}, invalid
	}
	if err != nil {
		return Tokens{}, err
	}
	var out Tokens
	reused := false // the revocation must commit, so the transaction ends normally
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := lockFamily(ctx, tx, family); err != nil {
			return err
		}
		var sid, customer string
		var rotated, revoked, expired bool
		err := tx.QueryRow(ctx, `SELECT id::text, customer_id::text, rotated_at IS NOT NULL,
			revoked_at IS NOT NULL, expires_at <= now() FROM sessions WHERE refresh_hash = $1 FOR UPDATE`,
			refreshHash(token)).Scan(&sid, &customer, &rotated, &revoked, &expired)
		if errors.Is(err, pgx.ErrNoRows) {
			return invalid
		}
		if err != nil {
			return err
		}
		if rotated && !revoked {
			slog.Warn("refresh token reuse, revoking the session family", "family", family)
			if _, err := tx.Exec(ctx, "UPDATE sessions SET revoked_at = now() WHERE family = $1::uuid AND revoked_at IS NULL", family); err != nil {
				return err
			}
			reused = true
			return nil
		}
		if revoked || expired {
			return invalid
		}
		if _, err := tx.Exec(ctx, "UPDATE sessions SET rotated_at = now() WHERE id = $1::uuid", sid); err != nil {
			return err
		}
		out, err = s.newSession(ctx, tx, customer, family)
		return err
	})
	if err != nil {
		return Tokens{}, err
	}
	if reused {
		return Tokens{}, invalid
	}
	return out, nil
}

// Logout revokes every session of the family behind the access token, under the family lock, so a
// refresh running at the same time either finishes before (and its new session is revoked here) or
// runs after (and finds the family revoked).
func (s *Service) Logout(ctx context.Context, c Claims) error {
	var family string
	err := s.pool.QueryRow(ctx, "SELECT family::text FROM sessions WHERE id = $1::uuid", c.SessionID).Scan(&family)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := lockFamily(ctx, tx, family); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, "UPDATE sessions SET revoked_at = now() WHERE family = $1::uuid AND revoked_at IS NULL", family)
		return err
	})
}

// Authenticate checks an access token: signature and expiry, then that its session is not revoked,
// so a logout (or a detected token theft) stops access tokens at once, not after 15 minutes.
// A rotated session stays usable until its access token expires: requests in flight during a
// refresh must not fail.
func (s *Service) Authenticate(ctx context.Context, token string) (Claims, error) {
	c, err := parseJWT(s.secret, token, s.now())
	if err != nil {
		return Claims{}, err
	}
	var live bool
	err = s.pool.QueryRow(ctx, "SELECT revoked_at IS NULL FROM sessions WHERE id = $1::uuid AND customer_id = $2::uuid",
		c.SessionID, c.Subject).Scan(&live)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && !live) {
		return Claims{}, errBadToken
	}
	if err != nil {
		return Claims{}, err
	}
	return c, nil
}

type Customer struct {
	ID    string
	Email string
}

func (s *Service) Customer(ctx context.Context, id string) (Customer, error) {
	c := Customer{ID: id}
	err := s.pool.QueryRow(ctx, "SELECT email FROM customers WHERE id = $1::uuid", id).Scan(&c.Email)
	if errors.Is(err, pgx.ErrNoRows) {
		return c, clientErr(401, "auth.session_invalid", "session expired, sign in again")
	}
	return c, err
}

// ShopUserID returns the shop account id of a customer (for checkout and orders).
func (s *Service) ShopUserID(ctx context.Context, customerID string) (int, error) {
	var id int
	err := s.pool.QueryRow(ctx, "SELECT shop_user_id FROM customers WHERE id = $1::uuid", customerID).Scan(&id)
	return id, err
}
