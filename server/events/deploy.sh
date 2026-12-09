#!/usr/bin/env bash
# Deploys the v2-events ingest service. Needs an authenticated gcloud with
# rights on the project. Safe to re-run. Only touches v2-events, the
# v2_analytics dataset and v2-events-sa.
set -euo pipefail
cd "$(dirname "$0")"
PROJECT="${PROJECT:-veromap-508618}"
REGION="${REGION:-europe-west4}"
SA="v2-events-sa@${PROJECT}.iam.gserviceaccount.com"

# 1) Country database (DB-IP Lite, CC BY 4.0). Kept in memory by the service.
if [ ! -s data/dbip-country-lite.csv.gz ]; then
  for m in "$(date +%Y-%m)" "$(date -d '-1 month' +%Y-%m)"; do
    if curl -fsSL "https://download.db-ip.com/free/dbip-country-lite-${m}.csv.gz" -o data/dbip-country-lite.csv.gz; then break; fi
  done
fi

# 1b) Datacenter / cloud IP ranges (AWS, GCP, Azure, Hetzner, DigitalOcean, OVH, Linode, Vultr)
node tools/fetch-ranges.js

# 2) Service account (idempotent) and table-level insert permission only.
gcloud iam service-accounts describe "$SA" --project "$PROJECT" >/dev/null 2>&1 || \
  gcloud iam service-accounts create v2-events-sa --project "$PROJECT" \
    --display-name "V2 events ingest (BigQuery insert only)"
bq add-iam-policy-binding --member="serviceAccount:${SA}" \
  --role=roles/bigquery.dataEditor "${PROJECT}:v2_analytics.events" >/dev/null

# 3) Cloud Run: public ingest, tiny, capped.
gcloud run deploy v2-events --project "$PROJECT" --region "$REGION" --source . \
  --service-account "$SA" --allow-unauthenticated \
  --min-instances 0 --max-instances 3 --concurrency 80 \
  --cpu 1 --memory 512Mi --timeout 30 \
  --set-env-vars "ALLOWED_ORIGIN=https://aurelijus98.github.io,BQ_DATASET=v2_analytics,BQ_TABLE=events"
gcloud run services describe v2-events --project "$PROJECT" --region "$REGION" --format='value(status.url)'
