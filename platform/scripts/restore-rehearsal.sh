#!/usr/bin/env bash
# Cloud SQL backup / PITR restore rehearsal into a scratch instance (Phase 1 Task 1.6).
#
# Ask the owner BEFORE running (creates a billable temporary Cloud SQL instance) and BEFORE deleting the scratch
# instance at the end (Rule 1 & §6).
#
# Usage:
#   PROJECT_ID=groceryhub-stage SOURCE_INSTANCE=grocery-hub-stage-pg ./scripts/restore-rehearsal.sh
set -euo pipefail
USE_DEPLOYER=0 source "$(dirname "$0")/common.sh"
need gcloud

SOURCE_INSTANCE="${SOURCE_INSTANCE:-grocery-hub-stage-pg}"
STAMP="$(date -u +%Y%m%d-%H%M%S)"
SCRATCH_INSTANCE="${SCRATCH_INSTANCE:-${SOURCE_INSTANCE}-drill-${STAMP}}"

echo "Source instance : ${SOURCE_INSTANCE} (${PROJECT_ID})"
echo "Scratch target  : ${SCRATCH_INSTANCE}"
read -r -p "Create temporary clone/restore instance ${SCRATCH_INSTANCE}? Type 'restore': " ans
[ "$ans" = "restore" ] || { echo "Aborted."; exit 1; }

START_EPOCH="$(date +%s)"
START_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "Restore started at ${START_UTC}"

# PITR clone to the latest transaction log point on the private VPC network.
gcloud sql instances clone "$SOURCE_INSTANCE" "$SCRATCH_INSTANCE" \
  --project="$PROJECT_ID" \
  --async=false

END_EPOCH="$(date +%s)"
END_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ELAPSED="$((END_EPOCH - START_EPOCH))"

SCRATCH_IP="$(gcloud sql instances describe "$SCRATCH_INSTANCE" --project="$PROJECT_ID" --format='value(ipAddresses[0].ipAddress)')"
echo "Restore finished at ${END_UTC} (elapsed: ${ELAPSED}s, private IP: ${SCRATCH_IP})"

say "Running flyway-inventory job against restored scratch instance ${SCRATCH_INSTANCE}"
gcloud run jobs execute grocery-hub-flyway-inventory \
  --project="$PROJECT_ID" \
  --region="$REGION" \
  --update-env-vars="PGHOST=${SCRATCH_IP}" \
  --wait

echo ""
echo "Record the timings above in grocery-hub-channel-api/docs/launch/RESTORE-DRILL.md:"
echo "  Start UTC : ${START_UTC}"
echo "  End UTC   : ${END_UTC}"
echo "  Elapsed   : ${ELAPSED} seconds"
echo ""
echo "IMPORTANT (Rule 1): Ask the owner for explicit approval before deleting ONLY ${SCRATCH_INSTANCE}:"
echo "  gcloud sql instances patch ${SCRATCH_INSTANCE} --project=${PROJECT_ID} --no-deletion-protection"
echo "  gcloud sql instances delete ${SCRATCH_INSTANCE} --project=${PROJECT_ID}"

