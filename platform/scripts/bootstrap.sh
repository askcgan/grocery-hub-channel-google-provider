#!/usr/bin/env bash
# One-time project bootstrap for platform/ (Phase 1 Task 1.1).
# Run by a billing/project owner as themselves AFTER explicit approval:
#   PROJECT_ID=groceryhub-stage ./scripts/bootstrap.sh
#
# Creates the project if missing, links billing account 01117C-63500F-CD5FD5, enables the core APIs, creates the
# versioned GCS state bucket gs://<project>-tfstate (uniform access + public access prevention), and creates the
# least-privilege terraform-deployer service account (no keys, impersonated by DEPLOYER_USERS).
set -euo pipefail
USE_DEPLOYER=0 source "$(dirname "$0")/common.sh"
need gcloud

ME="$(gcloud config get-value account 2>/dev/null)"
DEPLOYER_USERS="${DEPLOYER_USERS:-user:${ME}}"

say "Project ${PROJECT_ID} (signed in as ${ME})"
if gcloud projects describe "$PROJECT_ID" --format='value(projectId)' >/dev/null 2>&1; then
  echo "Project ${PROJECT_ID} already exists."
else
  gcloud projects create "$PROJECT_ID" --name="Grocery Hub Stage"
fi

say "Linking billing account ${BILLING_ACCOUNT}"
gcloud billing projects link "$PROJECT_ID" --billing-account="$BILLING_ACCOUNT"

say "Enabling Phase 1 APIs"
gcloud services enable \
  artifactregistry.googleapis.com \
  billingbudgets.googleapis.com \
  cloudbuild.googleapis.com \
  cloudresourcemanager.googleapis.com \
  cloudscheduler.googleapis.com \
  compute.googleapis.com \
  firebase.googleapis.com \
  firebasehosting.googleapis.com \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  logging.googleapis.com \
  monitoring.googleapis.com \
  pubsub.googleapis.com \
  run.googleapis.com \
  secretmanager.googleapis.com \
  servicenetworking.googleapis.com \
  serviceusage.googleapis.com \
  sqladmin.googleapis.com \
  storage.googleapis.com \
  --project="$PROJECT_ID"

say "Terraform remote state bucket gs://${STATE_BUCKET} (${REGION})"
if gcloud storage buckets describe "gs://${STATE_BUCKET}" --project="$PROJECT_ID" >/dev/null 2>&1; then
  echo "State bucket already exists."
else
  gcloud storage buckets create "gs://${STATE_BUCKET}" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --default-storage-class=STANDARD \
    --uniform-bucket-level-access \
    --public-access-prevention
fi
gcloud storage buckets update "gs://${STATE_BUCKET}" --versioning
printf '{"rule":[{"action":{"type":"Delete"},"condition":{"isLive":false,"daysSinceNoncurrentTime":30}}]}' > /tmp/tfstate-lifecycle.json
gcloud storage buckets update "gs://${STATE_BUCKET}" --lifecycle-file=/tmp/tfstate-lifecycle.json
rm -f /tmp/tfstate-lifecycle.json

say "Deployer service account ${DEPLOYER_SA}"
gcloud iam service-accounts describe "$DEPLOYER_SA" --project="$PROJECT_ID" >/dev/null 2>&1 || \
  gcloud iam service-accounts create terraform-deployer \
    --project="$PROJECT_ID" \
    --display-name="Terraform deployer (platform)" \
    --description="Runs Terraform for platform/. Impersonated by authorized humans; never has user-managed keys."

# roles/iam.serviceAccountUser (iam.serviceAccounts.actAs) is needed to create Cloud Run services/jobs, Cloud Scheduler
# jobs (oauth_token) and Cloud Build triggers that run as the runtime service accounts; without it the first apply fails
# with "Permission 'iam.serviceaccounts.actAs' denied".
for ROLE in \
  roles/artifactregistry.admin \
  roles/billing.costsManager \
  roles/browser \
  roles/cloudbuild.builds.editor \
  roles/cloudscheduler.admin \
  roles/cloudsql.admin \
  roles/compute.networkAdmin \
  roles/firebase.admin \
  roles/iam.roleAdmin \
  roles/iam.securityAdmin \
  roles/iam.serviceAccountAdmin \
  roles/iam.serviceAccountUser \
  roles/logging.configWriter \
  roles/monitoring.admin \
  roles/pubsub.admin \
  roles/run.admin \
  roles/secretmanager.admin \
  roles/servicenetworking.networksAdmin \
  roles/serviceusage.serviceUsageAdmin \
  roles/storage.admin; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${DEPLOYER_SA}" \
    --role="$ROLE" \
    --condition=None \
    --quiet >/dev/null
  echo "  granted $ROLE"
done

# Billing budget creation also requires roles/billing.admin or billing.budgetsAdmin on the billing account.
gcloud billing accounts add-iam-policy-binding "$BILLING_ACCOUNT" \
  --member="serviceAccount:${DEPLOYER_SA}" \
  --role="roles/billing.costsManager" \
  --quiet >/dev/null || echo "  note: grant billing budget permission on ${BILLING_ACCOUNT} if needed"

IFS=',' read -r -a MEMBERS <<< "$DEPLOYER_USERS"
for M in "${MEMBERS[@]}"; do
  gcloud iam service-accounts add-iam-policy-binding "$DEPLOYER_SA" \
    --project="$PROJECT_ID" \
    --member="$M" \
    --role=roles/iam.serviceAccountTokenCreator \
    --quiet >/dev/null
  echo "  $M may impersonate ${DEPLOYER_SA}"
done

say "Bootstrap complete. Next: review terraform.tfvars, then run ./scripts/plan.sh"

