# Platform stack: API, Cloud SQL PostgreSQL 16, Secret Manager containers, least-privilege service accounts,
# Cloud Run services & jobs, Cloud Scheduler night/weekend stop, Pub/Sub consumer-backed topics, budgets & alerts.
#
# Refuses to plan until acknowledge_billable_resources = true in terraform.tfvars, and every plan is checked by
# tools/cost-guard.py before apply.

resource "terraform_data" "billing_acknowledged" {
  lifecycle {
    precondition {
      condition     = var.acknowledge_billable_resources
      error_message = "This stack creates billable resources (Cloud SQL bills while active). Set acknowledge_billable_resources = true in terraform.tfvars when you mean to plan/apply; see README.md for the cost breakdown."
    }
    precondition {
      condition     = !(var.environment == "stage" && var.api_min_instances > 0)
      error_message = "Stage Cloud Run services must keep min-instances = 0 (Phase 1 Rule 6)."
    }
    precondition {
      condition     = !(var.environment == "stage" && var.db_high_availability)
      error_message = "Stage Cloud SQL must be single-zone (db_high_availability = false, Phase 1 Rule 6)."
    }
  }
}

data "google_project" "this" {
  project_id = var.project_id
}

locals {
  is_prod          = var.environment == "prod"
  db_instance_name = var.db_instance_name != "" ? var.db_instance_name : "grocery-hub-${var.environment}-pg"
  db_tier          = var.db_tier != "" ? var.db_tier : (local.is_prod ? "db-custom-2-7680" : "db-custom-1-3840")
  db_disk_size_gb  = var.db_disk_size_gb > 0 ? var.db_disk_size_gb : (local.is_prod ? 20 : 10)
  db_disk_limit_gb = var.db_disk_limit_gb > 0 ? var.db_disk_limit_gb : (local.is_prod ? 50 : 20)
  api_max_inst     = var.api_max_instances > 0 ? var.api_max_instances : (local.is_prod ? 4 : 2)
  gateway_enabled  = var.enable_dummy_gateway != null ? var.enable_dummy_gateway : !local.is_prod
  api_url          = "https://grocery-hub-channel-api-${data.google_project.this.number}.${var.region}.run.app"
  # The budget must be in the billing account's own currency (review finding P1-8); scripts/plan.sh reads it from the
  # billing account and passes budget_currency_code. Default amounts are the same money in each currency
  # (about $35 stage / $230 prod).
  budget_currency = upper(var.budget_currency_code)
  budget_defaults = {
    USD = { stage = 35, prod = 230 }
    INR = { stage = 3000, prod = 19500 }
  }
  budget_amount    = var.budget_amount > 0 ? var.budget_amount : local.budget_defaults[local.budget_currency][local.is_prod ? "prod" : "stage"]
  docs_bucket_name = "${var.project_id}-tenant-documents"
  pubsub_agent     = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

# APIs required by the platform stack. disable_on_destroy = false prevents accidental service disruption.
resource "google_project_service" "apis" {
  for_each = toset([
    "artifactregistry.googleapis.com",
    "billingbudgets.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "cloudscheduler.googleapis.com",
    "compute.googleapis.com",
    "firebase.googleapis.com",
    "firebasehosting.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "pubsub.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    "servicenetworking.googleapis.com",
    "serviceusage.googleapis.com",
    "sqladmin.googleapis.com",
    "storage.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
  depends_on         = [terraform_data.billing_acknowledged]
}

# ---- Artifact Registry (Docker images in asia-south1) --------------------------------------------------------------

resource "google_artifact_registry_repository" "images" {
  location      = var.region
  repository_id = var.image_repository
  description   = "Grocery Hub container images (${var.environment})"
  format        = "DOCKER"

  docker_config {
    immutable_tags = false
  }

  cleanup_policies {
    id     = "keep-recent-versions"
    action = "KEEP"
    most_recent_versions {
      keep_count = var.images_keep_recent
    }
  }

  cleanup_policies {
    id     = "delete-older-versions"
    action = "DELETE"
    condition {
      older_than = "${var.images_delete_after_days * 86400}s"
    }
  }

  vulnerability_scanning_config {
    enablement_config = var.scan_images ? "INHERITED" : "DISABLED"
  }

  depends_on = [google_project_service.apis]
}

# ---- Private bucket for tenant compliance documents ----------------------------------------------------------------

resource "google_storage_bucket" "tenant_documents" {
  name                        = local.docs_bucket_name
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  soft_delete_policy {
    retention_duration_seconds = 7 * 86400
  }

  versioning {
    enabled = true
  }

  depends_on = [google_project_service.apis]
}

