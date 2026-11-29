# Stage Cloud SQL night & weekend stop/start schedule (Phase 1 Task 1.2 & Rule 6).
#
# Stops the stage database at 21:00 IST on weekdays (Mon–Fri) and starts it at 08:00 IST on weekdays (Mon–Fri).
# Nothing runs on Saturday or Sunday, keeping the database stopped ~61% of the week (65 active hours / 168 total hours).
# Never created on prod (count = 0 when environment == "prod").

resource "google_cloud_scheduler_job" "db_stop_weeknights" {
  count       = local.is_prod ? 0 : 1
  name        = "stage-db-stop-2100-ist"
  description = "Stops stage Cloud SQL at 21:00 IST Mon–Fri (stays stopped over the weekend)."
  region      = var.region
  schedule    = "0 21 * * 1-5"
  time_zone   = "Asia/Kolkata"

  http_target {
    http_method = "PATCH"
    uri         = "https://sqladmin.googleapis.com/sql/v1beta4/projects/${var.project_id}/instances/${google_sql_database_instance.postgres.name}"
    headers = {
      "Content-Type" = "application/json"
    }
    body = base64encode(jsonencode({
      settings = {
        activationPolicy = "NEVER"
      }
    }))

    oauth_token {
      service_account_email = google_service_account.db_scheduler.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.apis,
    google_project_iam_member.db_scheduler_activation,
  ]
}

resource "google_cloud_scheduler_job" "db_start_weekdays" {
  count       = local.is_prod ? 0 : 1
  name        = "stage-db-start-0800-ist"
  description = "Starts stage Cloud SQL at 08:00 IST Mon–Fri."
  region      = var.region
  schedule    = "0 8 * * 1-5"
  time_zone   = "Asia/Kolkata"

  http_target {
    http_method = "PATCH"
    uri         = "https://sqladmin.googleapis.com/sql/v1beta4/projects/${var.project_id}/instances/${google_sql_database_instance.postgres.name}"
    headers = {
      "Content-Type" = "application/json"
    }
    body = base64encode(jsonencode({
      settings = {
        activationPolicy = "ALWAYS"
      }
    }))

    oauth_token {
      service_account_email = google_service_account.db_scheduler.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [
    google_project_service.apis,
    google_project_iam_member.db_scheduler_activation,
  ]
}

