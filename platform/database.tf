# Cloud SQL for PostgreSQL 16 (Enterprise edition, private IP only, automated backups + PITR).
#
# Stage: db-custom-1-3840 (1 vCPU / 3.75 GB), zonal, 10 GB SSD (capped at 20 GB), 3-day backups & PITR in asia-south1,
#        stopped weeknights 21:00–08:00 IST and all weekend via Cloud Scheduler (scheduler.tf).
# Prod:  db-custom-2-7680 (2 vCPU / 7.5 GB), zonal at launch, 20 GB SSD (capped at 50 GB), 7-day backups & PITR with
#        cross-region backup copies stored in asia-south2 (Delhi).

resource "google_sql_database_instance" "postgres" {
  name                = local.db_instance_name
  database_version    = "POSTGRES_16"
  region              = var.region
  deletion_protection = var.db_deletion_protection

  settings {
    tier                        = local.db_tier
    edition                     = "ENTERPRISE"
    availability_type           = var.db_high_availability ? "REGIONAL" : "ZONAL"
    activation_policy           = "ALWAYS"
    disk_type                   = "PD_SSD"
    disk_size                   = local.db_disk_size_gb
    disk_autoresize             = true
    disk_autoresize_limit       = local.db_disk_limit_gb
    deletion_protection_enabled = var.db_deletion_protection

    data_cache_config {
      data_cache_enabled = false
    }

    ip_configuration {
      ipv4_enabled                                  = false
      private_network                               = google_compute_network.main.id
      enable_private_path_for_google_cloud_services = true
      ssl_mode                                      = "ENCRYPTED_ONLY"
    }

    # Backups start at 14:00 UTC (19:30 IST), while the stage instance is awake before its 21:00 IST stop schedule.
    backup_configuration {
      enabled                        = true
      start_time                     = "14:00"
      location                       = local.is_prod ? var.backup_region : var.region
      point_in_time_recovery_enabled = true
      transaction_log_retention_days = local.is_prod ? 7 : 3
      backup_retention_settings {
        retained_backups = local.is_prod ? 7 : 3
        retention_unit   = "COUNT"
      }
    }

    # Query logging is explicitly off (Task 1.8); Query Insights provides free aggregate latency diagnostics.
    database_flags {
      name  = "cloudsql.iam_authentication"
      value = "on"
    }
    database_flags {
      name  = "log_statement"
      value = "none"
    }
    database_flags {
      name  = "max_connections"
      value = "100"
    }

    insights_config {
      query_insights_enabled  = true
      record_application_tags = true
      record_client_address   = false
    }

    user_labels = {
      app        = "grocery-hub-channel"
      stack      = "platform"
      env        = var.environment
      managed-by = "terraform"
    }
  }

  # Cloud Scheduler toggles activation_policy between ALWAYS and NEVER on stage; ignore drift on that field.
  lifecycle {
    ignore_changes = [
      settings[0].activation_policy,
    ]
  }

  depends_on = [
    google_project_service.apis,
    google_service_networking_connection.private_vpc_connection,
  ]
}

resource "google_sql_database" "grocery_hub" {
  name      = "grocery_hub"
  instance  = google_sql_database_instance.postgres.name
  charset   = "UTF8"
  collation = "en_US.UTF8"
}

# Application PostgreSQL user. Password is NOT set in Terraform so it never enters terraform.tfstate; set it out of
# band to match Secret Manager's channel-api-db-password secret:
#   gcloud sql users set-password grocery_app --instance=<instance> --prompt-for-password
resource "google_sql_user" "app" {
  name     = var.db_app_user
  instance = google_sql_database_instance.postgres.name

  lifecycle {
    ignore_changes = [password]
  }
}

