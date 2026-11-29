#!/usr/bin/env bash
# Applies the exact saved plan (tfplan) after re-checking tools/cost-guard.py and asking for confirmation.
set -euo pipefail
source "$(dirname "$0")/common.sh"
need terraform; need python3
cd "$STACK_DIR"
[ -f tfplan ] || { echo "No saved plan. Run ./scripts/plan.sh first." >&2; exit 1; }

terraform show -json tfplan > tfplan.json
python3 "$COST_GUARD" tfplan.json || { rm -f tfplan.json; echo "Not applied." >&2; exit 1; }
rm -f tfplan.json

terraform show -no-color tfplan | tail -n 5
read -r -p "Apply this plan to ${PROJECT_ID}? Type 'apply': " answer
[ "$answer" = "apply" ] || { echo "Not applied."; exit 1; }
terraform apply -input=false tfplan
rm -f tfplan
say "Applied. Run ./scripts/verify.sh to verify endpoints and security gates."

