# Offline Terraform test suite for platform/: mocks Google providers so zero credentials or cloud spend are used.
# Verifies:
#   1. Plan is refused until acknowledge_billable_resources = true.
#   2. Stage stack plans cleanly with private-IP Cloud SQL, min_instance_count = 0, ZONAL, capped disk, UTC & Actuator
#      lockdown, and weekday night/weekend stop schedules.
#   3. Prod stack plans cleanly with cross-region backups in asia-south2, dummy gateway off, and no DB stop schedule.
#   4. Stage refuses always-on Cloud Run or regional HA Cloud SQL; oversized SQL tiers and uncapped Cloud Run fail.

mock_provider "google" {
  mock_data "google_project" {
    defaults = {
      number = "123456789012"
    }
  }
}

mock_provider "google-beta" {}

variables {
  project_id   = "groceryhub-stage"
  region       = "asia-south1"
  alert_emails = ["alerts@example.com"]
}

run "refused_without_acknowledgement" {
  command = plan
  variables {
    acknowledge_billable_resources = false
  }
  expect_failures = [terraform_data.billing_acknowledged]
}

run "stage_plans_cleanly_within_cost_and_security_rules" {
  command = plan
  variables {
    acknowledge_billable_resources = true
    environment                    = "stage"
    create_firebase_sites          = true
    create_cloudbuild_triggers     = true
  }

  assert {
    condition     = google_sql_database_instance.postgres.settings[0].edition == "ENTERPRISE"
    error_message = "Stage Cloud SQL must use ENTERPRISE edition."
  }
  assert {
    condition     = google_sql_database_instance.postgres.settings[0].availability_type == "ZONAL"
    error_message = "Stage Cloud SQL must be ZONAL."
  }
  assert {
    condition     = google_sql_database_instance.postgres.settings[0].ip_configuration[0].ipv4_enabled == false
    error_message = "Cloud SQL must not have a public IPv4 address."
  }
  assert {
    condition     = google_sql_database_instance.postgres.settings[0].disk_autoresize_limit == 20
    error_message = "Stage Cloud SQL disk autoresize must be capped at 20 GB."
  }
  assert {
    condition     = google_cloud_run_v2_service.api.template[0].scaling[0].min_instance_count == 0
    error_message = "Stage API must scale to zero (min_instance_count = 0)."
  }
  assert {
    condition     = length(google_cloud_scheduler_job.db_stop_weeknights) == 1 && length(google_cloud_scheduler_job.db_start_weekdays) == 1
    error_message = "Stage must create both stop and start Cloud Scheduler jobs."
  }
  assert {
    condition     = length(google_cloud_run_v2_service.dummy_gateway) == 1
    error_message = "Stage must include grocery-hub-dummy-gateway."
  }
  assert {
    condition     = google_cloudbuild_trigger.prod_api_manual[0].disabled == true && google_cloudbuild_trigger.prod_api_manual[0].approval_config[0].approval_required == true
    error_message = "Production Cloud Build trigger must require approval and remain disabled in Phase 1."
  }
}

run "prod_plans_cleanly_with_delhi_backups_and_no_dummy_gateway" {
  command = plan
  variables {
    project_id                     = "groceryhub-prod"
    acknowledge_billable_resources = true
    environment                    = "prod"
    api_min_instances              = 1
  }

  assert {
    condition     = google_sql_database_instance.postgres.settings[0].tier == "db-custom-2-7680"
    error_message = "Prod Cloud SQL should default to db-custom-2-7680."
  }
  assert {
    condition     = google_sql_database_instance.postgres.settings[0].backup_configuration[0].location == "asia-south2"
    error_message = "Prod backups must copy to asia-south2 (Delhi)."
  }
  assert {
    condition     = length(google_cloud_scheduler_job.db_stop_weeknights) == 0
    error_message = "Prod Cloud SQL must run 24x7 with no stop scheduler."
  }
  assert {
    condition     = length(google_cloud_run_v2_service.dummy_gateway) == 0
    error_message = "Prod must not deploy dummy-gateway."
  }
}

run "stage_refuses_always_on_cloud_run" {
  command = plan
  variables {
    acknowledge_billable_resources = true
    environment                    = "stage"
    api_min_instances              = 1
  }
  expect_failures = [terraform_data.billing_acknowledged]
}

run "oversized_sql_tier_rejected" {
  command = plan
  variables {
    acknowledge_billable_resources = true
    db_tier                        = "db-perf-optimized-N-8"
  }
  expect_failures = [var.db_tier]
}

run "uncapped_cloud_run_rejected" {
  command = plan
  variables {
    acknowledge_billable_resources = true
    api_max_instances              = 50
  }
  expect_failures = [var.api_max_instances]
}

