-- Socialinės funkcijos: vartotojai, balsai, komentarai, kategorijos, slaptos vietos, moderavimas
CREATE TABLE IF NOT EXISTS users (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  display_name text NOT NULL DEFAULT '' CHECK (char_length(display_name) <= 40),
  token_hash   bytea UNIQUE NOT NULL,                 -- sha256(bearer token); pats tokenas DB nesaugomas
  created_at   timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE spots ADD COLUMN IF NOT EXISTS taken_at timestamptz;
ALTER TABLE spots ADD COLUMN IF NOT EXISTS user_id uuid REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE spots ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'other'
  CHECK (category IN ('secret','history','nature','urban','viewpoint','abandoned','water','other'));
ALTER TABLE spots ADD COLUMN IF NOT EXISTS score int NOT NULL DEFAULT 0;
ALTER TABLE spots ADD COLUMN IF NOT EXISTS comments_count int NOT NULL DEFAULT 0;
-- slaptos vietos: viešai rodoma apytikslė vieta (~300 m), tiksli – tik autoriui
ALTER TABLE spots ADD COLUMN IF NOT EXISTS approx boolean NOT NULL DEFAULT false;
ALTER TABLE spots ADD COLUMN IF NOT EXISTS public_geom geometry(Point, 4326);
UPDATE spots SET public_geom = geom WHERE public_geom IS NULL;
CREATE INDEX IF NOT EXISTS spots_public_geom_idx ON spots USING gist (public_geom);
CREATE INDEX IF NOT EXISTS spots_score_idx ON spots (score DESC);

CREATE TABLE IF NOT EXISTS votes (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  spot_id uuid NOT NULL REFERENCES spots(id) ON DELETE CASCADE,
  value   smallint NOT NULL CHECK (value IN (-1, 1)),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, spot_id)
);

CREATE TABLE IF NOT EXISTS comments (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  spot_id    uuid NOT NULL REFERENCES spots(id) ON DELETE CASCADE,
  user_id    uuid REFERENCES users(id) ON DELETE SET NULL,
  body       text NOT NULL CHECK (char_length(body) BETWEEN 1 AND 1000),
  hidden     boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS comments_spot_idx ON comments (spot_id, created_at);

CREATE TABLE IF NOT EXISTS reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  spot_id uuid REFERENCES spots(id) ON DELETE CASCADE,
  comment_id uuid REFERENCES comments(id) ON DELETE CASCADE,
  user_id uuid REFERENCES users(id) ON DELETE SET NULL,
  reason text NOT NULL DEFAULT '' CHECK (char_length(reason) <= 300),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- skaitiklių palaikymas trigeriais (feed'ui nereikia COUNT kiekvienam įrašui)
CREATE OR REPLACE FUNCTION votes_score() RETURNS trigger AS $$
BEGIN
  IF TG_OP IN ('INSERT','UPDATE') THEN UPDATE spots SET score = score + NEW.value WHERE id = NEW.spot_id; END IF;
  IF TG_OP IN ('DELETE','UPDATE') THEN UPDATE spots SET score = score - OLD.value WHERE id = OLD.spot_id; END IF;
  RETURN NULL;
END $$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS votes_score_t ON votes;
CREATE TRIGGER votes_score_t AFTER INSERT OR UPDATE OR DELETE ON votes FOR EACH ROW EXECUTE FUNCTION votes_score();

CREATE OR REPLACE FUNCTION comments_count() RETURNS trigger AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN UPDATE spots SET comments_count = comments_count + 1 WHERE id = NEW.spot_id;
  ELSIF TG_OP = 'DELETE' THEN UPDATE spots SET comments_count = comments_count - 1 WHERE id = OLD.spot_id; END IF;
  RETURN NULL;
END $$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS comments_count_t ON comments;
CREATE TRIGGER comments_count_t AFTER INSERT OR DELETE ON comments FOR EACH ROW EXECUTE FUNCTION comments_count();

-- Martin plytelės – tik viešos koordinatės
CREATE OR REPLACE FUNCTION spots_mvt(z integer, x integer, y integer)
RETURNS bytea AS $$
  SELECT ST_AsMVT(t, 'spots', 4096, 'geom') FROM (
    SELECT n, id::text, title, thumb, color, category, score,
           ST_AsMVTGeom(ST_Transform(public_geom, 3857), ST_TileEnvelope(z, x, y), 4096, 64, true) AS geom
    FROM spots
    WHERE NOT hidden AND public_geom && ST_Transform(ST_TileEnvelope(z, x, y, margin => 0.0625), 4326)
  ) t;
$$ LANGUAGE sql STABLE PARALLEL SAFE;
