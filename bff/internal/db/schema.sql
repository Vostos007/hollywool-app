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

CREATE INDEX IF NOT EXISTS variants_product_idx ON variants (product_id);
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
