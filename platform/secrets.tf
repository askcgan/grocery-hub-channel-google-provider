# Secret Manager secret containers ONLY (Phase 1 Rule 3 & Outcome 4).
#
# No google_secret_manager_secret_version resources exist in Terraform, so secret values NEVER enter terraform.tfstate,
# build logs, or repository files. Secret versions are added out of band by the owner via:
#   gcloud secrets versions add <secret-id> --project=<project> --data-file=-

locals {
  secret_ids = toset([
    "channel-api-db-password",
    "channel-api-jwt-secret",
    "gateway-api-key",
    "gateway-signing-secret",
    "google-maps-server-api-key",
    "geo-subject-salt",
    "assistant-anthropic-api-key",
    "otp-provider-config",
    # Password for the one stage admin that docs/launch/scripts/seed-stage.sh enables (review finding P0-1). Read by
    # the person running the seed (gcloud secrets versions access); no service account is granted access to it.
    "stage-admin-password",
  ])

  secret_replica_locations = local.is_prod ? [var.region, var.backup_region] : [var.region]
}

resource "google_secret_manager_secret" "secrets" {
  for_each  = local.secret_ids
  secret_id = each.value

  replication {
    user_managed {
      dynamic "replicas" {
        for_each = local.secret_replica_locations
        content {
          location = replicas.value
        }
      }
    }
  }

  depends_on = [google_project_service.apis]
}

