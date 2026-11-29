# Shared settings for the platform Terraform scripts. Override with environment variables:
#   PROJECT_ID=groceryhub-stage REGION=asia-south1 ./scripts/plan.sh
PROJECT_ID="${PROJECT_ID:-groceryhub-stage}"
REGION="${REGION:-asia-south1}"
BILLING_ACCOUNT="${BILLING_ACCOUNT:-01117C-63500F-CD5FD5}"
STATE_BUCKET="${STATE_BUCKET:-${PROJECT_ID}-tfstate}"
STACK_DIR="$(cd "${STACK_DIR:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)"
COST_GUARD="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/tools/cost-guard.py"

DEPLOYER_SA="${DEPLOYER_SA:-terraform-deployer@${PROJECT_ID}.iam.gserviceaccount.com}"
USE_DEPLOYER="${USE_DEPLOYER:-1}"
if [ "$USE_DEPLOYER" = "1" ]; then export GOOGLE_IMPERSONATE_SERVICE_ACCOUNT="$DEPLOYER_SA"; fi

need() { command -v "$1" >/dev/null 2>&1 || { echo "Missing '$1'. Run in Cloud Shell or install it locally." >&2; exit 1; }; }
say() { printf '\n== %s\n' "$*"; }

