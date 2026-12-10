#!/usr/bin/env bash
# Builds + pushes the two images and deploys Cloud Run service v2-auth (europe-west2).
# One-time setup (already done 2026-12-10): database v2_kratos + user on Cloud SQL "veromap",
# secrets v2-kratos-{db-password,dsn,secrets-cookie,secrets-cipher,oidc-providers,smtp-uri},
# service account v2-auth-run (cloudsql.client + secretAccessor on those secrets),
# Artifact Registry repo "v2". Secrets are never printed.
# Usage: FROM_ADDRESS=info@veromaps.com TAG=v2 ./deploy.sh   (run from server/auth/cloudrun)
set -euo pipefail
cd "$(dirname "$0")/.."
P=veromap-508618; REG=europe-west2-docker.pkg.dev/$P/v2; TAG=${TAG:?}
PUBLIC_URL=https://v2-auth-751570540627.europe-west2.run.app
docker build -t "$REG/auth-kratos:$TAG" -f cloudrun/Dockerfile.kratos .
docker build -t "$REG/auth-agegate:$TAG" -f cloudrun/Dockerfile.agegate .
docker push -q "$REG/auth-kratos:$TAG"; docker push -q "$REG/auth-agegate:$TAG"
digest() { gcloud artifacts docker images describe "$1" --format='value(image_summary.fully_qualified_digest)'; }
KRATOS_IMAGE=$(digest "$REG/auth-kratos:$TAG") AGEGATE_IMAGE=$(digest "$REG/auth-agegate:$TAG") \
PUBLIC_URL=$PUBLIC_URL FROM_ADDRESS=${FROM_ADDRESS:?} CPU_THROTTLING=${CPU_THROTTLING:-true} \
  envsubst < cloudrun/service.template.yaml > /tmp/v2-auth-service.yaml
gcloud run services replace /tmp/v2-auth-service.yaml --region europe-west2 --project $P
gcloud run services add-iam-policy-binding v2-auth --region europe-west2 --project $P \
  --member=allUsers --role=roles/run.invoker >/dev/null
curl -fsS "$PUBLIC_URL/health/ready" && echo
