# Firebase Hosting sites (Decision D4, Tasks 1.4 & 1.5) and Cloud Build triggers (Task 1.3).

# ---- Firebase Hosting sites (ops console + one site per tenant slug) -----------------------------------------------

resource "google_firebase_project" "default" {
  provider   = google-beta
  count      = var.create_firebase_sites ? 1 : 0
  project    = var.project_id
  depends_on = [google_project_service.apis]
}

resource "google_firebase_hosting_site" "console" {
  provider   = google-beta
  count      = var.create_firebase_sites ? 1 : 0
  project    = var.project_id
  site_id    = "${var.project_id}-ops"
  depends_on = [google_firebase_project.default]
}

resource "google_firebase_hosting_site" "storefronts" {
  provider   = google-beta
  for_each   = var.create_firebase_sites ? toset(var.tenant_slugs) : toset([])
  project    = var.project_id
  site_id    = "${var.project_id}-${each.value}"
  depends_on = [google_firebase_project.default]
}

# ---- Cloud Build triggers (enabled once GitHub App connection is linked in Cloud Console) --------------------------
# Stage triggers fire automatically on pushes to `main`.
# Prod trigger requires manual approval and stays disabled in Phase 1 (Task 1.3).

locals {
  build_repos = var.create_cloudbuild_triggers ? {
    "api" = {
      repo_name = "grocery-hub-channel-api"
      filename  = "cloudbuild.yaml"
    }
    "dummy-gateway" = {
      repo_name = "grocery-hub-dummy-gateway"
      filename  = "cloudbuild.yaml"
    }
    "assistant" = {
      repo_name = "grocery-hub-channel-ai"
      filename  = "frameworks/langgraph/cloudbuild.yaml"
    }
    "console-ui" = {
      repo_name = "grocery-hub-channel-ui"
      filename  = "cloudbuild.yaml"
    }
    "storefront-ui" = {
      repo_name = "grocery-hub-channel-storefront-ui"
      filename  = "cloudbuild.yaml"
    }
  } : {}
}

resource "google_cloudbuild_trigger" "stage_main" {
  for_each        = local.is_prod ? {} : local.build_repos
  name            = "stage-${each.key}-main"
  location        = var.region
  description     = "Stage auto-deploy for ${each.value.repo_name} on push to main"
  service_account = google_service_account.cloudbuild_deployer.id
  filename        = each.value.filename

  github {
    owner = var.github_owner
    name  = each.value.repo_name
    push {
      branch = "^main$"
    }
  }

  substitutions = {
    _ENV           = "stage"
    _REGION        = var.region
    _REPO          = var.image_repository
    _SQL_INSTANCE  = google_sql_database_instance.postgres.connection_name
    _DB_PRIVATE_IP = google_sql_database_instance.postgres.private_ip_address
    _API_URL       = google_cloud_run_v2_service.api.uri
    _GATEWAY_URL   = local.gateway_enabled ? google_cloud_run_v2_service.dummy_gateway[0].uri : ""
    _ASSISTANT_URL = google_cloud_run_v2_service.assistant.uri
  }

  depends_on = [google_project_service.apis]
}

# Production manual trigger with human approval gate, kept disabled during Phase 1 (Task 1.3).
resource "google_cloudbuild_trigger" "prod_api_manual" {
  count           = var.create_cloudbuild_triggers ? 1 : 0
  name            = "prod-api-manual-approved"
  location        = var.region
  description     = "Production manual deploy trigger for grocery-hub-channel-api (requires approval; disabled in Phase 1)."
  disabled        = true
  service_account = google_service_account.cloudbuild_deployer.id
  filename        = "cloudbuild.yaml"

  approval_config {
    approval_required = true
  }

  github {
    owner = var.github_owner
    name  = "grocery-hub-channel-api"
    push {
      branch = "^main$"
    }
  }

  substitutions = {
    _ENV    = "prod"
    _REGION = var.region
    _REPO   = var.image_repository
  }

  depends_on = [google_project_service.apis]
}

