-- Read model of the catalog. Filled by the sync worker (later) or the seed loader (tests, demo stand).
-- Idempotent: safe to run on every start.
CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE TABLE IF NOT EXISTS catalog_meta (
    key   text PRIMARY KEY,
    value jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS products (
    id                text PRIMARY KEY,
    slug              text NOT NULL UNIQUE,
    name              text NOT NULL,
    brand             text NOT NULL DEFAULT '',
    section_path      text[] NOT NULL,
    doc               jsonb NOT NULL,          -- contract Product
    tile              jsonb NOT NULL,          -- contract ProductTile
    facets            jsonb NOT NULL,          -- {"brand": ["x"], "season": ["winter"], ...}
    price_min         bigint NOT NULL,
    price_per100g_min bigint,
    in_stock          boolean NOT NULL,
    popularity        integer NOT NULL DEFAULT 0,
    created_at        timestamptz NOT NULL,
    search_text       text NOT NULL,
    version           text NOT NULL            -- hash of doc, used as ETag
);

CREATE INDEX IF NOT EXISTS products_section_idx ON products USING gin (section_path);
CREATE INDEX IF NOT EXISTS products_facets_idx ON products USING gin (facets jsonb_path_ops);
CREATE INDEX IF NOT EXISTS products_search_trgm_idx ON products USING gin (search_text gin_trgm_ops);
CREATE INDEX IF NOT EXISTS products_popularity_idx ON products (popularity DESC);

CREATE TABLE IF NOT EXISTS variants (
    id           text PRIMARY KEY,
    product_id   text NOT NULL REFERENCES products (id) ON DELETE CASCADE,
    position     integer NOT NULL,
    color_number text,
    color_label  text,
    doc          jsonb NOT NULL              -- contract Variant
);

-- Shop (Bitrix offer) id of the variant: what checkout sends to the shop module. NULL: not sold in the app.
ALTER TABLE variants ADD COLUMN IF NOT EXISTS shop_product_id integer;
CREATE INDEX IF NOT EXISTS variants_product_idx ON variants (product_id);
CREATE UNIQUE INDEX IF NOT EXISTS variants_shop_product_idx ON variants (shop_product_id);
CREATE INDEX IF NOT EXISTS variants_color_number_idx ON variants (color_number);
CREATE INDEX IF NOT EXISTS variants_color_label_trgm_idx ON variants USING gin (lower(color_label) gin_trgm_ops);

-- Carts. Guest carts are found by id (X-Cart-Id); customer carts by user_id (after login, later).
CREATE TABLE IF NOT EXISTS carts (
    id         uuid PRIMARY KEY,
    user_id    text UNIQUE,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS carts_updated_idx ON carts (updated_at);

CREATE TABLE IF NOT EXISTS cart_lines (
    cart_id    uuid NOT NULL REFERENCES carts (id) ON DELETE CASCADE,
    variant_id text NOT NULL,
    quantity   integer NOT NULL CHECK (quantity BETWEEN 1 AND 999),
    services   text[] NOT NULL DEFAULT '{}',
    added_at   timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (cart_id, variant_id)
);

-- Customers of the app: one row per verified e-mail, linked to the shop account (Bitrix user id).
CREATE TABLE IF NOT EXISTS customers (
    id           uuid PRIMARY KEY,
    email        text NOT NULL UNIQUE,
    shop_user_id integer NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now()
);

-- One-time login codes. Only an HMAC of the code is stored.
CREATE TABLE IF NOT EXISTS otp_challenges (
    id         uuid PRIMARY KEY,
    email      text NOT NULL,
    code_hash  bytea NOT NULL,
    attempts   integer NOT NULL DEFAULT 0,
    client_ip  text NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    used_at    timestamptz
);

CREATE INDEX IF NOT EXISTS otp_email_idx ON otp_challenges (email, created_at DESC);
CREATE INDEX IF NOT EXISTS otp_ip_idx ON otp_challenges (client_ip, created_at DESC);

-- Refresh-token sessions. Rotation keeps a family; reuse of a rotated token revokes the family.
CREATE TABLE IF NOT EXISTS sessions (
    id           uuid PRIMARY KEY,
    family       uuid NOT NULL,
    customer_id  uuid NOT NULL REFERENCES customers (id) ON DELETE CASCADE,
    refresh_hash bytea NOT NULL UNIQUE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    expires_at   timestamptz NOT NULL,
    rotated_at   timestamptz,
    revoked_at   timestamptz
);

CREATE INDEX IF NOT EXISTS sessions_family_idx ON sessions (family);

-- Checkout quotes: what the shop engine computed for a customer's cart. An order is created from a
-- quote; a quote is valid for a short time and only while the cart is unchanged.
CREATE TABLE IF NOT EXISTS quotes (
    id           uuid PRIMARY KEY,
    customer_id  uuid NOT NULL REFERENCES customers (id) ON DELETE CASCADE,
    cart_hash    text NOT NULL,
    request      jsonb NOT NULL,   -- shop module request (userId, lines, locationCode, coupon, bonusToSpend)
    delivery_ids integer[] NOT NULL,
    payment_ids  integer[] NOT NULL,
    variants     jsonb NOT NULL,   -- shop product id -> variant id
    created_at   timestamptz NOT NULL DEFAULT now(),
    expires_at   timestamptz NOT NULL
);

CREATE INDEX IF NOT EXISTS quotes_customer_idx ON quotes (customer_id, created_at DESC);

-- Idempotency-Keys of order attempts, so a retry reaches the shop (which replays it) even after the
-- first attempt emptied the cart.
CREATE TABLE IF NOT EXISTS order_attempts (
    idem_key    uuid PRIMARY KEY,
    customer_id uuid NOT NULL REFERENCES customers (id) ON DELETE CASCADE,
    quote_id    uuid NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now()
);
