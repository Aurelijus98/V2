-- Search by place name (app/website search box): trigram index, so "%castle%" is an index scan, not a full table scan.
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE INDEX IF NOT EXISTS spots_title_trgm ON spots USING gin (lower(title) gin_trgm_ops) WHERE NOT hidden;
-- Per-category counts for the Explore → Groups page
CREATE INDEX IF NOT EXISTS spots_category_visible ON spots (category) WHERE NOT hidden;
