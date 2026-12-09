# v2-events: first-party analytics ingest

Cloud Run service that accepts batched analytics events from the V2 app (web and Android),
validates them, tags the traffic (human / bot / test) and streams them into BigQuery.

- GCP project `veromap-508618`, region `europe-west4`
- Service `v2-events` (public ingest, min instances 0, max 3, 512 MiB, concurrency 80)
- Service account `v2-events-sa`: only `roles/bigquery.dataEditor` on the table `v2_analytics.events`
- BigQuery dataset `v2_analytics` (europe-west4), table `events` (partitioned by day on `ts`, clustered by `name`, 400 day partition expiry)
- Nothing here touches the old `veromap` Cloud Run service or its Cloud SQL.

## API

`POST /v1/events` (also `POST /`) with a JSON body (send it as `text/plain` from browsers so no CORS preflight is needed):

```json
{
  "anon_id": "…", "install_id": "…|null", "install_time": "ISO|ms",
  "platform": "web|android", "app_version": "2.0.0+1",
  "screen": {"w": 390, "h": 844, "dpr": 3}, "locale": "en-US", "tz": "Europe/Amsterdam",
  "device": {"manufacturer": "", "model": "", "os": "", "os_version": "", "browser": ""},
  "flags": {"webdriver": false, "headless": false},
  "input": {"pointer": 12},
  "consent": {"mode": "user", "ms": 2300},
  "events": [{"event_id": "…", "ts": 1760000000000, "session_id": "…", "name": "map_tap", "props": {}}]
}
```

Limits: 200 events and 256 KB per batch, props at most 8 KB per event, event names `^[a-z][a-z0-9_]{0,63}$`,
ids 8 to 64 chars. Responses: `204` stored, `400` invalid, `403` wrong origin, `413` too large,
`429` rate limited (per IP, in memory), `503` BigQuery unavailable (client keeps the batch and retries).

- CORS: only `https://aurelijus98.github.io`. Requests without an `Origin` (the Android app, curl) are accepted. Any other origin gets `403`.
- Dedupe: `event_id` is also used as the BigQuery `insertId` (best effort) and duplicates inside a batch are dropped. Use `COUNT(DISTINCT event_id)` for exact counts.
- Timestamps: the client time is kept if it is within 7 days in the past and 5 minutes in the future, otherwise `received_at` is used.

## Privacy

- The IP address is never stored. It is used in memory for (a) the country lookup (DB-IP Lite, CC BY 4.0, <https://db-ip.com>), (b) a datacenter range check and (c) the rate limiter (hashed with a random per-process salt, RAM only).
- Cloud Run's own request log (platform level, not our code) contains the client IP for a short default retention. If that matters, add a Logging exclusion for `run.googleapis.com/requests` on this service.
- The app sends nothing before the user taps Allow. Declining sends nothing at all.

## Bot / test tagging (server side)

Each batch gets one verdict that is written to `is_bot`, `bot_reason` and `traffic_type` on every row:

- `crawler_ua`, `no_ua`: known crawler / HTTP-library User-Agent list
- `headless`, `webdriver`: HeadlessChrome UA, or `navigator.webdriver` / headless reported by the client
- `datacenter_<provider>`: IP inside published AWS, GCP, Azure, Hetzner, DigitalOcean, OVH, Linode or Vultr ranges (refreshed on every deploy)
- `event_rate`: more than 300 events per minute for one `anon_id` (per instance, in memory)
- `no_input`: 10 or more events in a batch but zero pointer or touch events reported
- `no_consent_interaction`, `instant_consent`: no user consent click reported, or the click came less than 150 ms after the prompt appeared
- `traffic_type = 'test'` when the request has `?vm_test=1`, header `X-VM-Test: 1` or `"test": true` in the body (our own verification runs). Test traffic keeps its `bot_reason`.
- otherwise `bot` if any reason applies, else `human`.

All saved views read `events_human` (`traffic_type = 'human'`). `traffic_summary` shows everything.
This is heuristic: a determined bot can fake all of this, and a human on a VPN in a datacenter range will be tagged `bot`.

## Deploy

```
./deploy.sh          # fetches the country DB and datacenter ranges, builds from source, deploys
./apply_views.sh     # (re)creates the saved views from sql/views.sql
npm test             # unit tests (validation, geo, rate limit, traffic tagging)
```

The BigQuery dataset and table were created once with `bq mk` using `sql/schema.json`
(`--time_partitioning_field ts --clustering_fields name`).

## Views (all humans only)

`daily_users_sessions`, `top_events`, `map_tap_heat_grid`, `search_funnel`, `last_event_before_exit`,
`users_last_seen`, `inactive_users_by_device` (inactive 7 and 30 days per device model), plus
`events_human` and `traffic_summary`.

## Cost at about 30M events per month

Roughly 30M events x ~400 bytes = 12 GB per month. Streaming inserts about 0.6 USD, storage mostly inside the free 10 GB
(first month), queries inside the free 1 TB, Cloud Run about 1.5M requests (batches of ~20) inside the free 2M.
Expected total about 1 to 5 USD per month, capped by max 3 instances. A 10 EUR budget alert exists on the billing account
("V2 analytics (BigQuery) 10 EUR").

## TODO

- Uninstall detection: later, via FCM token `UNREGISTERED` checks once push notifications exist. Until then churn is only visible as "last seen" (`users_last_seen`, `inactive_users_by_device`).
