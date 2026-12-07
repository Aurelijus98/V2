-- 003: ready for hundreds of thousands of spots and users
-- Every feed sort and every map tile is now answered from an index, so cost no longer grows with the table size.

-- Stories may be up to 5000 characters (the API and the UI already allow it; the old 2000 limit made long stories fail).
ALTER TABLE spots DROP CONSTRAINT IF EXISTS spots_description_check;
ALTER TABLE spots ADD CONSTRAINT spots_description_check CHECK (char_length(description) <= 5000);

-- 1080 px version for the feed and the detail panel (NULL for older uploads: the client falls back to `photo`).
ALTER TABLE spots ADD COLUMN IF NOT EXISTS photo_m text;

UPDATE spots SET public_geom = geom WHERE public_geom IS NULL;
ALTER TABLE spots ALTER COLUMN public_geom SET NOT NULL;

-- Public position in Web Mercator, kept by Postgres: tiles are cut without transforming every row.
ALTER TABLE spots ADD COLUMN IF NOT EXISTS geom_3857 geometry(Point, 3857)
  GENERATED ALWAYS AS (ST_Transform(public_geom, 3857)) STORED;
CREATE INDEX IF NOT EXISTS spots_geom_3857_idx ON spots USING gist (geom_3857) WHERE NOT hidden;

-- "Hot" ranking that does not depend on now(), so it can be stored and indexed
-- (the old formula re-ranked the whole table on every feed request).
-- Each 10x more votes is worth HOT_HALFLIFE seconds of freshness (36 h): newer posts win unless older ones are much better.
CREATE OR REPLACE FUNCTION spot_hot(score int, comments int, created timestamptz) RETURNS double precision
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT sign(score + comments * 0.5)::float8 * log(greatest(abs(score + comments * 0.5), 1)::float8)
       + (extract(epoch FROM created)::float8 - 1735689600) / 129600
$$;
ALTER TABLE spots ADD COLUMN IF NOT EXISTS hot double precision
  GENERATED ALWAYS AS (spot_hot(score, comments_count, created_at)) STORED;

-- Feed indexes (keyset pagination: ORDER BY <key> DESC, n DESC). New = n DESC (bigserial grows with created_at).
DROP INDEX IF EXISTS spots_score_idx;
DROP INDEX IF EXISTS spots_created_idx;
DROP INDEX IF EXISTS spots_geom_idx;                 -- exact position is only read by id
DROP INDEX IF EXISTS spots_public_geom_idx;          -- replaced by the geography index below
CREATE INDEX IF NOT EXISTS spots_hot_idx ON spots (hot DESC, n DESC) WHERE NOT hidden;
CREATE INDEX IF NOT EXISTS spots_top_idx ON spots (score DESC, n DESC) WHERE NOT hidden;
-- "Near me": nearest-first by real distance on the sphere, straight from the index (also correct near the poles and the date line).
CREATE INDEX IF NOT EXISTS spots_public_geog_idx ON spots USING gist ((public_geom::geography)) WHERE NOT hidden;

-- Foreign keys need their own indexes, or deleting a user or spot scans whole tables.
CREATE INDEX IF NOT EXISTS votes_spot_idx ON votes (spot_id);
CREATE INDEX IF NOT EXISTS spots_user_idx ON spots (user_id) WHERE user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS comments_user_idx ON comments (user_id) WHERE user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS reports_spot_idx ON reports (spot_id) WHERE spot_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS reports_comment_idx ON reports (comment_id) WHERE comment_id IS NOT NULL;

-- Map tiles with server-side clustering (replaces spots_mvt and the client downloading every spot).
-- Each 512 px tile is split into an 8x8 grid (64 px cells): a cell with one spot returns that spot,
-- a cell with several returns one cluster at their centre, showing the newest photo, the count and the zoom that splits it;
-- neighbouring clusters closer than 48 px are then merged.
-- At z >= max_z every spot is returned on its own. Cells line up across tiles, so no spot appears twice.
DROP FUNCTION IF EXISTS spots_mvt(integer, integer, integer);
CREATE OR REPLACE FUNCTION spots_tile(z integer, x integer, y integer, max_z integer DEFAULT 16)
RETURNS bytea LANGUAGE plpgsql STABLE PARALLEL SAFE AS $$
DECLARE
  e geometry := ST_TileEnvelope(z, x, y);
  x0 float8 := ST_XMin(e);
  y0 float8 := ST_YMin(e);
  cell float8 := (ST_XMax(e) - ST_XMin(e)) / 8;
  tile bytea;
BEGIN
  IF z >= max_z THEN
    SELECT ST_AsMVT(t, 'spots', 4096, 'geom') INTO tile FROM (
      SELECT s.n, 1 AS count, s.id::text AS id, s.thumb, s.color, ST_AsMVTGeom(s.geom_3857, e, 4096, 64, true) AS geom
      FROM spots s WHERE NOT s.hidden AND s.geom_3857 && e
        AND ST_X(s.geom_3857) >= x0 AND ST_X(s.geom_3857) < x0 + 8 * cell
        AND ST_Y(s.geom_3857) >= y0 AND ST_Y(s.geom_3857) < y0 + 8 * cell
    ) t;
    RETURN tile;
  END IF;

  WITH pts AS (
    SELECT s.n, s.id, s.thumb, s.color, ST_X(s.geom_3857) AS px, ST_Y(s.geom_3857) AS py,
           floor((ST_X(s.geom_3857) - x0) / cell)::int AS cx, floor((ST_Y(s.geom_3857) - y0) / cell)::int AS cy
    FROM spots s WHERE NOT s.hidden AND s.geom_3857 && e
  ), cells AS (
    SELECT count(*)::int AS cnt, max(n) AS top, avg(px) AS mx, avg(py) AS my,
           min(px) AS x1, max(px) AS x2, min(py) AS y1, max(py) AS y2
    FROM pts WHERE cx BETWEEN 0 AND 7 AND cy BETWEEN 0 AND 7
    GROUP BY cx, cy
  ), linked AS (   -- second pass: cells whose centres ended up closer than 48 px merge, so markers do not pile up on grid lines
    SELECT ST_ClusterDBSCAN(ST_MakePoint(mx, my), eps => cell * 0.75, minpoints => 1) OVER () AS gid, * FROM cells
  ), groups AS (
    SELECT sum(cnt)::int AS cnt, max(top) AS top, sum(mx * cnt) / sum(cnt) AS mx, sum(my * cnt) / sum(cnt) AS my,
           greatest(max(x2) - min(x1), max(y2) - min(y1)) AS span
    FROM linked GROUP BY gid
  )
  SELECT ST_AsMVT(t, 'spots', 4096, 'geom') INTO tile FROM (
    SELECT c.top AS n, c.cnt AS count, p.id::text AS id, p.thumb, p.color,
           CASE WHEN c.cnt > 1 THEN least(max_z, greatest(z + 1,
             ceil(log(2::numeric, (64 * 40075016.686 / (512 * greatest(c.span, 0.01)))::numeric))))::int END AS ez,
           ST_AsMVTGeom(ST_SetSRID(ST_MakePoint(CASE WHEN c.cnt = 1 THEN p.px ELSE c.mx END,
                                                 CASE WHEN c.cnt = 1 THEN p.py ELSE c.my END), 3857), e, 4096, 64, true) AS geom
    FROM groups c JOIN pts p ON p.n = c.top
  ) t;
  RETURN tile;
END $$;
