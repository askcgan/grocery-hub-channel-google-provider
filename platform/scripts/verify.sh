#!/usr/bin/env bash
# Read-only verification of Phase 1 platform resources, Actuator lockdown (Rule 10), and Cloud SQL settings.
set -euo pipefail
USE_DEPLOYER=0 source "$(dirname "$0")/common.sh"
need gcloud; need curl

say "1. Enabled APIs in ${PROJECT_ID}"
gcloud services list --enabled --project="$PROJECT_ID" --format="value(config.name)" | sort

say "2. Cloud SQL instance settings (private IP only, backups + PITR)"
DB_INSTANCE="${DB_INSTANCE:-grocery-hub-stage-pg}"
gcloud sql instances describe "$DB_INSTANCE" --project="$PROJECT_ID" \
  --format="yaml(name,region,databaseVersion,settings.edition,settings.tier,settings.availabilityType,settings.ipConfiguration.ipv4Enabled,settings.backupConfiguration)"

say "3. Secret Manager containers (names only — never values)"
gcloud secrets list --project="$PROJECT_ID" --format="table(name,replication)"

say "4. Cloud Run services & min-instances check"
gcloud run services list --project="$PROJECT_ID" --region="$REGION" \
  --format="table(metadata.name,status.url,spec.template.metadata.annotations['autoscaling.knative.dev/minScale'])"

API_URL="$(gcloud run services describe grocery-hub-channel-api --project="$PROJECT_ID" --region="$REGION" --format='value(status.url)')"
say "5. API health & Rule 10 Actuator diagnostics lockdown (${API_URL})"
HTTP_HEALTH="$(curl -s -o /dev/null -w '%{http_code}' "${API_URL}/actuator/health")"
HTTP_HEAPDUMP="$(curl -s -o /dev/null -w '%{http_code}' "${API_URL}/actuator/heapdump")"
HTTP_THREADDUMP="$(curl -s -o /dev/null -w '%{http_code}' "${API_URL}/actuator/threaddump")"
echo "  /actuator/health     -> HTTP ${HTTP_HEALTH} (expected 200)"
echo "  /actuator/heapdump   -> HTTP ${HTTP_HEAPDUMP} (expected 404)"
echo "  /actuator/threaddump -> HTTP ${HTTP_THREADDUMP} (expected 404)"
[ "$HTTP_HEALTH" = "200" ] || { echo "FAIL: /actuator/health returned ${HTTP_HEALTH}" >&2; exit 1; }
[ "$HTTP_HEAPDUMP" = "404" ] || { echo "FAIL: /actuator/heapdump must return 404!" >&2; exit 1; }
[ "$HTTP_THREADDUMP" = "404" ] || { echo "FAIL: /actuator/threaddump must return 404!" >&2; exit 1; }

say "All read-only platform checks passed."

