#!/usr/bin/env sh
# Creates .env from .env.example with freshly generated random secrets. Never overwrites.
set -eu
cd "$(dirname "$0")"
if [ -f .env ]; then echo ".env already exists, leaving it alone."; exit 0; fi
rand() { head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c "$1"; }
sed -e "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$(rand 32)|" \
    -e "s|^SECRETS_COOKIE=.*|SECRETS_COOKIE=$(rand 48)|" \
    -e "s|^SECRETS_CIPHER=.*|SECRETS_CIPHER=$(rand 32)|" \
    .env.example > .env
chmod 600 .env
echo "Created .env with generated secrets (not printed)."
