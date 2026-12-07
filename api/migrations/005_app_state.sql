-- Small key/value table for one-off jobs (e.g. the first sync of places to the Gorse recommender)
CREATE TABLE IF NOT EXISTS app_state (
  key        text PRIMARY KEY,
  value      text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
