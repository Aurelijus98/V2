-- Žemėlapio klaidos ir trūkstamos vietos (programėlėje ＋ → Report a map error / Suggest a place).
-- Saugoma pas mus (ne išorinėse paslaugose), skaito moderatorius.
CREATE TABLE IF NOT EXISTS map_reports (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind       text NOT NULL CHECK (kind IN ('error', 'place')),
  topic      text NOT NULL DEFAULT '' CHECK (char_length(topic) <= 40),
  name       text NOT NULL DEFAULT '' CHECK (char_length(name) <= 120),
  note       text NOT NULL DEFAULT '' CHECK (char_length(note) <= 1000),
  geom       geometry(Point, 4326) NOT NULL,
  user_id    uuid REFERENCES users(id) ON DELETE SET NULL,
  status     text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'fixed', 'rejected')),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS map_reports_open_idx ON map_reports (created_at DESC) WHERE status = 'open';
