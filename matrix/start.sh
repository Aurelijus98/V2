#!/bin/sh
# Synapse (Matrix) for VeroMaps: chat only through the app.
#  • Login only with a short-lived JWT that our API issues to its signed-in users (no passwords, no open registration).
#  • Only the "veromaps" bot (the API) can publish rooms to the directory and create #aliases, so the only public rooms
#    are the official city / topic channels; people create direct messages and private friend groups.
#  • No federation by default (MATRIX_FEDERATION=1 turns it on; then MATRIX_SERVER_NAME must be your real domain).
# The config is written from environment variables on every start; keys and media stay in the /data volume.
set -eu
: "${MATRIX_SERVER_NAME:?}" "${MATRIX_JWT_SECRET:?}" "${MATRIX_DB_HOST:=db}" "${MATRIX_DB_USER:=terra}" "${MATRIX_DB_PASSWORD:=terra}" "${MATRIX_DB_NAME:=synapse}"
BOT="@${MATRIX_BOT:-veromaps}:${MATRIX_SERVER_NAME}"
mkdir -p /data/media_store
if [ "${MATRIX_FEDERATION:-0}" = "1" ]; then FED="client, federation"; WL=""; else FED="client"; WL="federation_domain_whitelist: []"; fi
cat > /data/homeserver.yaml <<YAML
server_name: "${MATRIX_SERVER_NAME}"
pid_file: /data/homeserver.pid
listeners:
  - { port: 8008, tls: false, type: http, x_forwarded: true, bind_addresses: ['0.0.0.0'], resources: [{ names: [${FED}], compress: false }] }
database:
  name: psycopg2
  args: { user: "${MATRIX_DB_USER}", password: "${MATRIX_DB_PASSWORD}", dbname: "${MATRIX_DB_NAME}", host: "${MATRIX_DB_HOST}", cp_min: 2, cp_max: 10 }
media_store_path: /data/media_store
signing_key_path: /data/signing.key
report_stats: false
suppress_key_server_warning: true
trusted_key_servers: []
${WL}
enable_registration: false
password_config: { enabled: false }
jwt_config: { enabled: true, secret: "${MATRIX_JWT_SECRET}", algorithm: HS256, subject_claim: sub, issuer: veromaps }
room_list_publication_rules: [{ user_id: "${BOT}", action: allow }, { action: deny }]
alias_creation_rules: [{ user_id: "${BOT}", alias: "*", room_id: "*", action: allow }, { action: deny }]
user_directory: { enabled: true, search_all_users: true, prefer_local_users: true }
require_auth_for_profile_requests: true
encryption_enabled_by_default_for_room_type: "off"
presence: { enabled: false }
url_preview_enabled: false
max_upload_size: 10M
allow_public_rooms_without_auth: false
allow_public_rooms_over_federation: false
forget_rooms_on_leave: true
# only our API can mint a login (JWT), and it logs in for the bot and when someone is first messaged – all from one address
# the bot creates all official channels on the first start
rc_room_creation: { per_second: 0.05, burst_count: 30 }
rc_login: { address: { per_second: 5, burst_count: 50 }, account: { per_second: 1, burst_count: 10 }, failed_attempts: { per_second: 0.2, burst_count: 5 } }
YAML
python -m synapse.app.homeserver -c /data/homeserver.yaml --generate-keys >/dev/null
exec python -m synapse.app.homeserver -c /data/homeserver.yaml
