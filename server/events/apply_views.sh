#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bq query --use_legacy_sql=false --location=europe-west4 < sql/views.sql
