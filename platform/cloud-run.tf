# Cloud Run v2 jobs (`api-migrate`, `flyway-inventory`) and services (`api`, `dummy-gateway`, `assistant`).
#
# All use EXECUTION_ENVIRONMENT_GEN2, scale to zero on stage (min_instance_count = 0), enforce UTC JVM timezone
# (ADR-001), lock down Actuator diagnostics to health,info only (Rule 10), and mount secrets from Secret Manager.

locals {
  jdbc_private_url = "jdbc:postgresql://${google_sql_database_instance.postgres.private_ip_address}:5432/${google_sql_database.grocery_hub.name}?sslmode=require"
  enabled_topics   = var.enable_media_topics ? "catalog.media.ingest-requested,grocery.order.lifecycle" : "grocery.order.lifecycle"
}

# ---- 1. Flyway migration Cloud Run Job (runs before new API revisions take traffic) --------------------------------

resource "google_cloud_run_v2_job" "api_migrate" {
  name                = "grocery-hub-channel-api-migrate"
  location            = var.region
  deletion_protection = false

  template {
    task_count = 1
    template {
      service_account       = google_service_account.api_migrate.email
      execution_environment = "EXECUTION_ENVIRONMENT_GEN2"
      max_retries           = 0
      timeout               = "300s"

      vpc_access {
        egress = "PRIVATE_RANGES_ONLY"
        network_interfaces {
          network    = google_compute_network.main.name
          subnetwork = google_compute_subnetwork.serverless.name
        }
      }

      containers {
        image = var.api_image
        resources {
          limits = {
            cpu    = "1"
            memory = "1Gi"
          }
        }
        env {
          name  = "JAVA_TOOL_OPTIONS"
          value = "-Duser.timezone=UTC"
        }
        env {
          name  = "SPRING_PROFILES_ACTIVE"
          value = var.environment
        }
        env {
          name  = "SPRING_MAIN_WEB_APPLICATION_TYPE"
          value = "none"
        }
        env {
          name  = "SPRING_FLYWAY_ENABLED"
          value = "true"
        }
        env {
          name  = "APP_R2DBC_ENABLED"
          value = "false"
        }
        env {
          name  = "MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE"
          value = "health,info"
        }
        env {
          name  = "SPRING_DATASOURCE_URL"
          value = local.jdbc_private_url
        }
        env {
          name  = "SPRING_DATASOURCE_USERNAME"
          value = google_sql_user.app.name
        }

        dynamic "env" {
          for_each = var.mount_secrets ? [1] : []
          content {
            name = "SPRING_DATASOURCE_PASSWORD"
            value_source {
              secret_key_ref {
                secret  = google_secret_manager_secret.secrets["channel-api-db-password"].secret_id
                version = "latest"
              }
            }
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.api_migrate_db_secret,
    google_project_iam_member.cloudsql_client,
  ]
}

# ---- 2. Flyway inventory verification job (runs docs/launch/scripts/flyway-inventory.sh inside VPC) ----------------

resource "google_cloud_run_v2_job" "flyway_inventory" {
  name                = "grocery-hub-flyway-inventory"
  location            = var.region
  deletion_protection = false

  template {
    task_count = 1
    template {
      service_account       = google_service_account.api_migrate.email
      execution_environment = "EXECUTION_ENVIRONMENT_GEN2"
      max_retries           = 0
      timeout               = "120s"

      vpc_access {
        egress = "PRIVATE_RANGES_ONLY"
        network_interfaces {
          network    = google_compute_network.main.name
          subnetwork = google_compute_subnetwork.serverless.name
        }
      }

      containers {
        image   = var.api_image
        command = ["/app/docs/launch/scripts/flyway-inventory.sh"]
        resources {
          limits = {
            cpu    = "1"
            memory = "512Mi"
          }
        }
        env {
          name  = "PGHOST"
          value = google_sql_database_instance.postgres.private_ip_address
        }
        env {
          name  = "PGPORT"
          value = "5432"
        }
        env {
          name  = "PGDATABASE"
          value = google_sql_database.grocery_hub.name
        }
        env {
          name  = "PGUSER"
          value = google_sql_user.app.name
        }
        env {
          name  = "PGSSLMODE"
          value = "require"
        }
        env {
          name  = "PSQL"
          value = "psql"
        }

        dynamic "env" {
          for_each = var.mount_secrets ? [1] : []
          content {
            name = "PGPASSWORD"
            value_source {
              secret_key_ref {
                secret  = google_secret_manager_secret.secrets["channel-api-db-password"].secret_id
                version = "latest"
              }
            }
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.api_migrate_db_secret,
    google_project_iam_member.cloudsql_client,
  ]
}

# ---- 3. Dummy Payment Gateway Cloud Run Service (stage only) -------------------------------------------------------

resource "google_cloud_run_v2_service" "dummy_gateway" {
  count               = local.gateway_enabled ? 1 : 0
  name                = "grocery-hub-dummy-gateway"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account                  = google_service_account.gateway_runtime.email
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    timeout                          = "60s"
    max_instance_request_concurrency = 40

    scaling {
      min_instance_count = 0
      max_instance_count = 3
    }

    vpc_access {
      egress = "PRIVATE_RANGES_ONLY"
      network_interfaces {
        network    = google_compute_network.main.name
        subnetwork = google_compute_subnetwork.serverless.name
      }
    }

    containers {
      image = var.gateway_image
      ports {
        container_port = 8080
      }
      resources {
        cpu_idle          = true
        startup_cpu_boost = true
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
      }
      env {
        name  = "JAVA_TOOL_OPTIONS"
        value = "-Duser.timezone=UTC"
      }
      env {
        name  = "SPRING_PROFILES_ACTIVE"
        value = var.environment
      }
      env {
        name  = "MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE"
        value = "health,info"
      }
      env {
        name  = "SPRING_DATASOURCE_URL"
        value = local.jdbc_private_url
      }
      env {
        name  = "SPRING_DATASOURCE_USERNAME"
        value = google_sql_user.app.name
      }
      env {
        name  = "GATEWAY_ALLOWED_ORIGINS"
        value = var.cors_allowed_origin_patterns
      }

      dynamic "env" {
        for_each = var.mount_secrets ? {
          SPRING_DATASOURCE_PASSWORD = "channel-api-db-password"
          GATEWAY_API_KEY            = "gateway-api-key"
          GATEWAY_SIGNING_SECRET     = "gateway-signing-secret"
        } : {}
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.secrets[env.value].secret_id
              version = "latest"
            }
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.gateway_runtime_secrets,
    google_project_iam_member.cloudsql_client,
  ]
}

resource "google_cloud_run_v2_service_iam_member" "dummy_gateway_public" {
  count    = local.gateway_enabled ? 1 : 0
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.dummy_gateway[0].name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# ---- 4. Grocery Hub Channel API Cloud Run Service ------------------------------------------------------------------

resource "google_cloud_run_v2_service" "api" {
  name                = "grocery-hub-channel-api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account                  = google_service_account.api_runtime.email
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    timeout                          = "3600s" # SSE /api/v1/ops/live streams run up to 55 min
    max_instance_request_concurrency = local.is_prod ? 80 : 40

    scaling {
      min_instance_count = var.api_min_instances
      max_instance_count = local.api_max_inst
    }

    vpc_access {
      egress = "PRIVATE_RANGES_ONLY"
      network_interfaces {
        network    = google_compute_network.main.name
        subnetwork = google_compute_subnetwork.serverless.name
      }
    }

    containers {
      image = var.api_image
      ports {
        container_port = 8080
      }
      resources {
        cpu_idle          = !local.is_prod
        startup_cpu_boost = true
        limits = {
          cpu    = "1"
          memory = local.is_prod ? "2Gi" : "1Gi"
        }
      }

      env {
        name  = "JAVA_TOOL_OPTIONS"
        value = "-Duser.timezone=UTC"
      }
      env {
        name  = "SPRING_PROFILES_ACTIVE"
        value = var.environment
      }
      env {
        name  = "GCP_PROJECT_ID"
        value = var.project_id
      }
      env {
        name  = "APP_R2DBC_ENABLED"
        value = "false"
      }
      env {
        name  = "MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE"
        value = "health,info"
      }
      env {
        name  = "LOG_LEVEL_SQL"
        value = "WARN"
      }
      env {
        name  = "LOG_STRUCTURED_FORMAT"
        value = "logstash"
      }
      env {
        name  = "SPRING_DATASOURCE_URL"
        value = local.jdbc_private_url
      }
      env {
        name  = "SPRING_DATASOURCE_USERNAME"
        value = google_sql_user.app.name
      }
      env {
        name  = "STOREFRONT_PLATFORM_DOMAINS"
        value = var.storefront_platform_domains
      }
      env {
        name  = "APP_CORS_ALLOWED_ORIGIN_PATTERNS"
        value = var.cors_allowed_origin_patterns
      }
      env {
        name  = "APP_STORAGE_PROVIDER"
        value = "gcs"
      }
      env {
        name  = "APP_STORAGE_GCS_BUCKET"
        value = google_storage_bucket.tenant_documents.name
      }
      env {
        name  = "APP_MEDIA_PUBLIC_BASE_URL"
        value = var.media_public_base_url
      }
      env {
        name  = "APP_EVENT_BROKER"
        value = "pubsub"
      }
      env {
        name  = "APP_MESSAGING_PUBLISH_DEFAULT"
        value = "false"
      }
      env {
        name  = "APP_MESSAGING_ENABLED_TOPICS"
        value = local.enabled_topics
      }
      env {
        name  = "OTP_PROVIDER"
        value = local.is_prod ? "twilio" : "log"
      }
      env {
        name  = "OTP_ALLOW_LOG_PROVIDER"
        value = local.is_prod ? "false" : "true"
      }
      env {
        name  = "GATEWAY_PROVIDER"
        value = local.gateway_enabled ? "dummy" : "cashfree"
      }
      env {
        name  = "GATEWAY_BASE_URL"
        value = local.gateway_enabled ? google_cloud_run_v2_service.dummy_gateway[0].uri : ""
      }
      env {
        # Where the gateway posts payment and refund results (review finding P1-5). The service cannot read its own
        # .uri (cycle), so this uses Cloud Run's deterministic URL: https://SERVICE-PROJECT_NUMBER.REGION.run.app
        name  = "GATEWAY_CALLBACK_URL"
        value = "${local.api_url}/api/v1/webhooks/gateway/payment"
      }

      dynamic "env" {
        for_each = var.mount_secrets ? {
          SPRING_DATASOURCE_PASSWORD = "channel-api-db-password"
          JWT_SECRET                 = "channel-api-jwt-secret"
          GATEWAY_API_KEY            = "gateway-api-key"
          GATEWAY_SIGNING_SECRET     = "gateway-signing-secret"
          GOOGLE_MAPS_SERVER_API_KEY = "google-maps-server-api-key"
          GEO_SUBJECT_SALT           = "geo-subject-salt"
        } : {}
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.secrets[env.value].secret_id
              version = "latest"
            }
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.api_runtime_secrets,
    google_project_iam_member.cloudsql_client,
  ]
}

resource "google_cloud_run_v2_service_iam_member" "api_public" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.api.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# ---- 5. Read-only Console Assistant Cloud Run Service (LangGraph) --------------------------------------------------

resource "google_cloud_run_v2_service" "assistant" {
  name                = "grocery-hub-assistant"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account                  = google_service_account.assistant_runtime.email
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2"
    timeout                          = "180s"
    max_instance_request_concurrency = 20

    scaling {
      min_instance_count = 0
      max_instance_count = 2
    }

    containers {
      image = var.assistant_image
      ports {
        container_port = 8080
      }
      resources {
        cpu_idle          = true
        startup_cpu_boost = true
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
      }

      env {
        name  = "GROCERY_API_BASE_URL"
        value = google_cloud_run_v2_service.api.uri
      }
      env {
        name  = "AGENT_MODEL_PROVIDER"
        value = "claude_api"
      }
      env {
        name  = "AGENT_MODEL"
        value = var.assistant_model
      }
      # Only offer the server default ("env") to the console; hide laptop-only claude_cli and local choices.
      env {
        name  = "AGENT_MODEL_CHOICES"
        value = ""
      }
      # Enforce read-only mode on stage/prod (Phase 1 Task 1.10 & AI-USAGE-RULES.md §2).
      env {
        name  = "AGENT_READ_ONLY"
        value = "true"
      }
      env {
        name  = "LANGSMITH_TRACING"
        value = "false"
      }
      env {
        name  = "ASSISTANT_CORS_ORIGINS"
        value = var.cors_allowed_origin_patterns
      }

      dynamic "env" {
        for_each = var.mount_secrets ? [1] : []
        content {
          name = "ANTHROPIC_API_KEY"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.secrets["assistant-anthropic-api-key"].secret_id
              version = "latest"
            }
          }
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_secret_manager_secret_iam_member.assistant_runtime_secret,
  ]
}

resource "google_cloud_run_v2_service_iam_member" "assistant_public" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.assistant.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
