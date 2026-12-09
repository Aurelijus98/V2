-- Saved views for V2 analytics. Apply with: ./apply_views.sh
-- Event names are defined in lib/core/analytics/events.dart.
-- Every view reads events_human (traffic_type = 'human'). Use traffic_summary
-- to see bots and test traffic.

CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.events_human` AS
SELECT * FROM `veromap-508618.v2_analytics.events` WHERE traffic_type = 'human';

-- All traffic by type and reason (bots, tests, humans), per day.
CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.traffic_summary` AS
SELECT
  DATE(ts) AS day,
  traffic_type,
  COALESCE(bot_reason, '') AS bot_reason,
  COUNT(*) AS events,
  COUNT(DISTINCT COALESCE(install_id, anon_id)) AS devices,
  COUNT(DISTINCT session_id) AS sessions
FROM `veromap-508618.v2_analytics.events`
GROUP BY day, traffic_type, bot_reason;

-- Daily active users (devices) and sessions.
CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.daily_users_sessions` AS
SELECT
  DATE(ts) AS day,
  platform,
  COUNT(DISTINCT COALESCE(install_id, anon_id)) AS users,
  COUNT(DISTINCT session_id) AS sessions,
  COUNT(*) AS events,
  COUNT(DISTINCT IF(name = 'session_start', event_id, NULL)) AS session_starts
FROM `veromap-508618.v2_analytics.events_human`
GROUP BY day, platform;

-- Most frequent events, last 30 days.
CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.top_events` AS
SELECT
  name,
  COUNT(*) AS n,
  COUNT(DISTINCT COALESCE(install_id, anon_id)) AS users,
  MAX(ts) AS last_seen
FROM `veromap-508618.v2_analytics.events_human`
WHERE ts >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY)
GROUP BY name
ORDER BY n DESC;

-- Where people tap: rounded to 0.1 degree cells, split by hit vs dead taps.
CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.map_tap_heat_grid` AS
SELECT
  ROUND(SAFE_CAST(JSON_VALUE(props, '$.lat') AS FLOAT64), 1) AS lat,
  ROUND(SAFE_CAST(JSON_VALUE(props, '$.lng') AS FLOAT64), 1) AS lng,
  COUNT(*) AS taps,
  COUNTIF(name = 'dead_tap') AS dead_taps,
  COUNTIF(name = 'rage_tap') AS rage_taps,
  COUNT(DISTINCT COALESCE(install_id, anon_id)) AS users
FROM `veromap-508618.v2_analytics.events_human`
WHERE name IN ('map_tap', 'dead_tap', 'rage_tap')
  AND JSON_VALUE(props, '$.lat') IS NOT NULL
GROUP BY lat, lng;

-- Search funnel per day: focused the box -> typed a query -> got results -> picked one.
CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.search_funnel` AS
WITH s AS (
  SELECT
    DATE(ts) AS day, session_id,
    LOGICAL_OR(name = 'search_focus') AS focused,
    LOGICAL_OR(name = 'search_query') AS queried,
    LOGICAL_OR(name = 'search_query' AND SAFE_CAST(JSON_VALUE(props, '$.result_count') AS INT64) > 0) AS got_results,
    LOGICAL_OR(name = 'search_select') AS selected
  FROM `veromap-508618.v2_analytics.events_human`
  WHERE name IN ('search_focus', 'search_query', 'search_select') AND session_id IS NOT NULL
  GROUP BY day, session_id
)
SELECT
  day,
  COUNT(*) AS sessions_with_search,
  COUNTIF(focused) AS focused,
  COUNTIF(queried) AS queried,
  COUNTIF(got_results) AS got_results,
  COUNTIF(selected) AS selected
FROM s
GROUP BY day;

-- What was the last thing people did before leaving (one row per session).
-- A session can end several times (backgrounded, then resumed); the latest wins.
CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.last_event_before_exit` AS
SELECT
  session_id,
  ANY_VALUE(COALESCE(install_id, anon_id)) AS user_key,
  MAX(IF(name = 'session_end', ts, NULL)) AS ended_at,
  ARRAY_AGG(IF(name NOT IN ('session_start', 'session_end', 'session_resume'), name, NULL) IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS last_event,
  ARRAY_AGG(IF(name = 'session_end', SAFE_CAST(JSON_VALUE(props, '$.duration_s') AS INT64), NULL) IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS duration_s,
  ARRAY_AGG(IF(name = 'session_end', JSON_VALUE(props, '$.last_action'), NULL) IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS last_action
FROM `veromap-508618.v2_analytics.events_human`
WHERE session_id IS NOT NULL
GROUP BY session_id;

-- Users per device that have gone quiet. user_key = install_id on Android
-- (a reinstall is a new install), anon_id on web.
CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.users_last_seen` AS
SELECT
  COALESCE(install_id, anon_id) AS user_key,
  ANY_VALUE(platform) AS platform,
  ARRAY_AGG(device_manufacturer IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS device_manufacturer,
  ARRAY_AGG(device_model IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS device_model,
  ARRAY_AGG(os_version IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS os_version,
  ARRAY_AGG(app_version IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS app_version,
  ARRAY_AGG(country IGNORE NULLS ORDER BY ts DESC LIMIT 1)[SAFE_OFFSET(0)] AS country,
  MIN(COALESCE(install_time, ts)) AS first_seen,
  MAX(ts) AS last_seen,
  COUNT(DISTINCT session_id) AS sessions,
  TIMESTAMP_DIFF(CURRENT_TIMESTAMP(), MAX(ts), DAY) AS days_inactive
FROM `veromap-508618.v2_analytics.events_human`
GROUP BY user_key;

CREATE OR REPLACE VIEW `veromap-508618.v2_analytics.inactive_users_by_device` AS
SELECT
  platform,
  COALESCE(device_manufacturer, '?') AS device_manufacturer,
  COALESCE(device_model, '?') AS device_model,
  COUNT(*) AS users_total,
  COUNTIF(days_inactive > 7) AS inactive_7d,
  COUNTIF(days_inactive > 30) AS inactive_30d,
  ROUND(SAFE_DIVIDE(COUNTIF(days_inactive > 7), COUNT(*)), 3) AS share_inactive_7d,
  ROUND(SAFE_DIVIDE(COUNTIF(days_inactive > 30), COUNT(*)), 3) AS share_inactive_30d
FROM `veromap-508618.v2_analytics.users_last_seen`
GROUP BY platform, device_manufacturer, device_model
ORDER BY users_total DESC;
