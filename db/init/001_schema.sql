CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS spots (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  n           bigserial UNIQUE,                       -- mažas skaitinis id (MapLibre klasteriams/ikonoms)
  title       text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 120),
  description text NOT NULL DEFAULT '' CHECK (char_length(description) <= 2000),
  author      text NOT NULL DEFAULT '' CHECK (char_length(author) <= 60),
  geom        geometry(Point, 4326) NOT NULL,
  photo       text NOT NULL,                          -- pilno dydžio (≤2048 px, webp)
  thumb       text NOT NULL,                          -- 256×256 webp markeriui
  width       int, height int,
  color       text NOT NULL DEFAULT '#888888',        -- dominuojanti spalva (placeholder)
  hidden      boolean NOT NULL DEFAULT false,         -- moderavimui
  taken_at    timestamptz,                            -- EXIF fotografavimo laikas (laiko juostai)
  created_at  timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE spots ADD COLUMN IF NOT EXISTS taken_at timestamptz;
CREATE INDEX IF NOT EXISTS spots_geom_idx ON spots USING gist (geom);
CREATE INDEX IF NOT EXISTS spots_created_idx ON spots (created_at DESC);

-- Martin funkcija: vektorinės plytelės dideliems kiekiams (milijonai taškų)
CREATE OR REPLACE FUNCTION spots_mvt(z integer, x integer, y integer)
RETURNS bytea AS $$
  SELECT ST_AsMVT(t, 'spots', 4096, 'geom') FROM (
    SELECT n, id::text, title, thumb, color,
           ST_AsMVTGeom(ST_Transform(geom, 3857), ST_TileEnvelope(z, x, y), 4096, 64, true) AS geom
    FROM spots
    WHERE NOT hidden AND geom && ST_Transform(ST_TileEnvelope(z, x, y, margin => 0.0625), 4326)
  ) t;
$$ LANGUAGE sql STABLE PARALLEL SAFE;
