# Least-privilege service accounts (Phase 1 Rule 5 & Task 1.2).
#
# - One runtime identity per Cloud Run service/job; one deployer identity for Cloud Build; one scheduler identity for
#   stage Cloud SQL stop/start.
# - Zero primitive roles (Owner/Editor), zero user-managed service account keys.
# - Secret access is granted per named secret; Pub/Sub access per named topic; Artifact Registry per named repo.

resource "google_service_account" "api_runtime" {
  account_id   = "api-runtime"
  display_name = "Grocery Hub API (Cloud Run runtime)"
  description  = "Runtime identity for grocery-hub-channel-api."
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "api_migrate" {
  account_id   = "api-migrate"
  display_name = "Grocery Hub API Flyway migrator (Cloud Run job)"
  description  = "Runtime identity for grocery-hub-channel-api-migrate and flyway-inventory jobs."
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "console_site" {
  account_id   = "console-site"
  display_name = "Operator console site identity"
  description  = "Identity for operator console site deployments."
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "storefront_site" {
  account_id   = "storefront-site"
  display_name = "Shopper storefront site identity"
  description  = "Identity for tenant storefront site deployments."
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "assistant_runtime" {
  account_id   = "assistant-runtime"
  display_name = "Console assistant (Cloud Run runtime)"
  description  = "Runtime identity for the read-only LangGraph console assistant."
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "gateway_runtime" {
  account_id   = "gateway-runtime"
  display_name = "Dummy payment gateway (Cloud Run runtime)"
  description  = "Runtime identity for grocery-hub-dummy-gateway on stage."
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "cloudbuild_deployer" {
  account_id   = "cloudbuild-deployer"
  display_name = "Cloud Build pipeline deployer"
  description  = "Builds images, runs api-migrate job, and deploys Cloud Run revisions."
  depends_on   = [google_project_service.apis]
}

resource "google_service_account" "db_scheduler" {
  account_id   = "db-scheduler"
  display_name = "Stage Cloud SQL night/weekend scheduler"
  description  = "Toggles Cloud SQL activationPolicy ALWAYS/NEVER on stage."
  depends_on   = [google_project_service.apis]
}

# ---- Project-level roles (only where GCP requires project scope: Cloud SQL client, logs, metrics) -------------------

locals {
  sql_client_members = toset([
    "api-runtime",
    "api-migrate",
    "gateway-runtime",
  ])
  sa_emails = {
    "api-runtime"       = google_service_account.api_runtime.email
    "api-migrate"       = google_service_account.api_migrate.email
    "console-site"      = google_service_account.console_site.email
    "storefront-site"   = google_service_account.storefront_site.email
    "assistant-runtime" = google_service_account.assistant_runtime.email
    "gateway-runtime"   = google_service_account.gateway_runtime.email
  }
  sa_names = {
    "api-runtime"       = google_service_account.api_runtime.name
    "api-migrate"       = google_service_account.api_migrate.name
    "console-site"      = google_service_account.console_site.name
    "storefront-site"   = google_service_account.storefront_site.name
    "assistant-runtime" = google_service_account.assistant_runtime.name
    "gateway-runtime"   = google_service_account.gateway_runtime.name
  }
}

resource "google_project_iam_member" "cloudsql_client" {
  for_each = local.sql_client_members
  project  = var.project_id
  role     = "roles/cloudsql.client"
  member   = "serviceAccount:${local.sa_emails[each.value]}"
}

resource "google_project_iam_member" "log_writer" {
  for_each = toset(concat(keys(local.sa_emails), ["cloudbuild-deployer"]))
  project  = var.project_id
  role     = "roles/logging.logWriter"
  member = each.value == "cloudbuild-deployer" ? (
    "serviceAccount:${google_service_account.cloudbuild_deployer.email}"
  ) : "serviceAccount:${local.sa_emails[each.value]}"
}

resource "google_project_iam_member" "metric_writer" {
  for_each = toset(["api-runtime", "assistant-runtime", "gateway-runtime"])
  project  = var.project_id
  role     = "roles/monitoring.metricWriter"
  member   = "serviceAccount:${local.sa_emails[each.value]}"
}

# ---- Secret Accessor on NAMED secrets only -------------------------------------------------------------------------

locals {
  api_secrets = toset([
    "channel-api-db-password",
    "channel-api-jwt-secret",
    "gateway-api-key",
    "gateway-signing-secret",
    "google-maps-server-api-key",
    "geo-subject-salt",
    "otp-provider-config",
  ])
  gateway_secrets = toset([
    "channel-api-db-password",
    "gateway-api-key",
    "gateway-signing-secret",
  ])
}

resource "google_secret_manager_secret_iam_member" "api_runtime_secrets" {
  for_each  = local.api_secrets
  secret_id = google_secret_manager_secret.secrets[each.value].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.api_runtime.member
}

resource "google_secret_manager_secret_iam_member" "api_migrate_db_secret" {
  secret_id = google_secret_manager_secret.secrets["channel-api-db-password"].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.api_migrate.member
}

resource "google_secret_manager_secret_iam_member" "gateway_runtime_secrets" {
  for_each  = local.gateway_secrets
  secret_id = google_secret_manager_secret.secrets[each.value].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.gateway_runtime.member
}

resource "google_secret_manager_secret_iam_member" "assistant_runtime_secret" {
  secret_id = google_secret_manager_secret.secrets["assistant-anthropic-api-key"].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.assistant_runtime.member
}

# ---- Bucket, Pub/Sub & Artifact Registry resource-scoped grants ----------------------------------------------------

resource "google_storage_bucket_iam_member" "api_tenant_documents" {
  bucket = google_storage_bucket.tenant_documents.name
  role   = "roles/storage.objectUser"
  member = google_service_account.api_runtime.member
}

resource "google_pubsub_topic_iam_member" "api_publishes_order_lifecycle" {
  topic  = google_pubsub_topic.order_lifecycle.id
  role   = "roles/pubsub.publisher"
  member = google_service_account.api_runtime.member
}

resource "google_pubsub_topic_iam_member" "api_publishes_media_ingest" {
  count  = var.enable_media_topics ? 1 : 0
  topic  = google_pubsub_topic.media_ingest[0].id
  role   = "roles/pubsub.publisher"
  member = google_service_account.api_runtime.member
}

resource "google_artifact_registry_repository_iam_member" "cloudbuild_pushes_images" {
  location   = google_artifact_registry_repository.images.location
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.cloudbuild_deployer.member
}

# ---- Cloud Build deployer roles (deploy Cloud Run services/jobs + attach runtime SAs + Firebase Hosting) -----------

resource "google_project_iam_member" "cloudbuild_run_developer" {
  project = var.project_id
  role    = "roles/run.developer"
  member  = google_service_account.cloudbuild_deployer.member
}

resource "google_project_iam_member" "cloudbuild_firebase_hosting" {
  project = var.project_id
  role    = "roles/firebasehosting.admin"
  member  = google_service_account.cloudbuild_deployer.member
}

resource "google_project_iam_member" "console_site_hosting" {
  project = var.project_id
  role    = "roles/firebasehosting.admin"
  member  = google_service_account.console_site.member
}

resource "google_project_iam_member" "storefront_site_hosting" {
  project = var.project_id
  role    = "roles/firebasehosting.admin"
  member  = google_service_account.storefront_site.member
}

resource "google_service_account_iam_member" "cloudbuild_uses_runtime_sas" {
  for_each           = local.sa_names
  service_account_id = each.value
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.cloudbuild_deployer.member
}

# ---- Custom minimal role for db-scheduler (get + update Cloud SQL instance activationPolicy only) ------------------

resource "google_project_iam_custom_role" "sql_activation_scheduler" {
  role_id     = "cloudSqlActivationScheduler"
  title       = "Cloud SQL Activation Policy Scheduler"
  description = "Allows Cloud Scheduler to start and stop the stage Cloud SQL instance."
  permissions = [
    "cloudsql.instances.get",
    "cloudsql.instances.update",
  ]
}

resource "google_project_iam_member" "db_scheduler_activation" {
  project = var.project_id
  role    = google_project_iam_custom_role.sql_activation_scheduler.id
  member  = google_service_account.db_scheduler.member
}

