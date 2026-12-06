-- Gyvos vietos dalinimasis (GPS pozicijos saugomos mūsų Traccar serveryje; čia – tik nuorodos į jas).
CREATE TABLE IF NOT EXISTS gps_shares (
  token      text PRIMARY KEY,                              -- atsitiktinis, nuorodoje ?follow=…
  user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL
);
CREATE INDEX IF NOT EXISTS gps_shares_user ON gps_shares (user_id, expires_at DESC);
