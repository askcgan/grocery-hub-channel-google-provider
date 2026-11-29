# ---- safety gate ---------------------------------------------------------------------------------------------------

variable "acknowledge_billable_resources" {
  description = "Must be true to plan or apply. Cloud SQL bills for every active hour (~$20–25/month on stage when stopped outside working hours; ~$125/month on prod). Set in terraform.tfvars only when you intend to run this stack."
  type        = bool
  default     = false
}

# ---- project, regions & environment --------------------------------------------------------------------------------

variable "project_id" {
  description = "Google Cloud project ID for this environment (e.g. groceryhub-stage or groceryhub-prod)."
  type        = string
  default     = "groceryhub-stage"
}

variable "environment" {
  description = "Deployment environment: stage or prod. Controls sizing, backup retention, cross-region backup copy, and night/weekend DB stop schedule."
  type        = string
  default     = "stage"
  validation {
    condition     = contains(["stage", "prod"], var.environment)
    error_message = "environment must be 'stage' or 'prod'."
  }
}

variable "region" {
  description = "Primary region for API, Cloud SQL, Artifact Registry, Secret Manager, and Cloud Build (Mumbai)."
  type        = string
  default     = "asia-south1"
}

variable "backup_region" {
  description = "Secondary Indian region for cross-region Cloud SQL backups and Secret Manager replication in prod (Delhi)."
  type        = string
  default     = "asia-south2"
}

# ---- billing budget & alerting -------------------------------------------------------------------------------------

variable "billing_account_id" {
  description = "Billing account ID (grocery-hub-billing-account)."
  type        = string
  default     = "01117C-63500F-CD5FD5"
}

variable "enable_billing_budget" {
  description = "Create the Cloud Billing budget (50% / 90% / 100% thresholds) for this project."
  type        = bool
  default     = true
}

variable "budget_amount" {
  description = "Monthly budget threshold in budget_currency_code. When 0: USD 35 stage / 230 prod, INR 3000 stage / 19500 prod."
  type        = number
  default     = 0
}

variable "budget_currency_code" {
  description = "ISO 4217 currency of the billing account (USD or INR). scripts/plan.sh reads it from the billing account; a budget in any other currency is rejected by the Billing API."
  type        = string
  default     = "USD"
  validation {
    condition     = contains(["USD", "INR"], upper(var.budget_currency_code))
    error_message = "budget_currency_code must be USD or INR (the billing account's currency); add a default amount in main.tf for any other currency."
  }
}

variable "alert_emails" {
  description = "Email addresses for Cloud Billing budget alerts and Cloud Monitoring alert policies."
  type        = list(string)
  default     = []
}

# ---- Artifact Registry ---------------------------------------------------------------------------------------------

variable "image_repository" {
  description = "Artifact Registry Docker repository name in var.region."
  type        = string
  default     = "grocery-hub"
}

variable "images_keep_recent" {
  description = "Newest image versions kept per package for instant rollback."
  type        = number
  default     = 10
}

variable "images_delete_after_days" {
  description = "Older image versions beyond images_keep_recent are deleted after this many days."
  type        = number
  default     = 30
}

variable "scan_images" {
  description = "Artifact Analysis on-push vulnerability scanning (~$0.26 per image scanned). Off by default on stage."
  type        = bool
  default     = false
}

# ---- Cloud SQL for PostgreSQL 16 -----------------------------------------------------------------------------------

variable "db_instance_name" {
  description = "Cloud SQL instance name. Empty = grocery-hub-<environment>-pg."
  type        = string
  default     = ""
}

variable "db_tier" {
  description = "Cloud SQL machine tier. Empty = db-custom-1-3840 (stage) or db-custom-2-7680 (prod). Validated to 1–2 vCPU or shared-core tiers."
  type        = string
  default     = ""
  validation {
    condition     = var.db_tier == "" || can(regex("^(db-f1-micro|db-g1-small|db-custom-[12]-[0-9]+)$", var.db_tier))
    error_message = "db_tier must be empty, db-f1-micro, db-g1-small, or db-custom-1-…/db-custom-2-… (enforced by tools/cost-guard.py)."
  }
}

variable "db_high_availability" {
  description = "Regional HA (doubles Cloud SQL compute cost). Off on stage and launch prod; enable only with a cost review."
  type        = bool
  default     = false
}

variable "db_disk_size_gb" {
  description = "Initial SSD disk size in GB. 0 = 10 GB (stage) or 20 GB (prod)."
  type        = number
  default     = 0
}

variable "db_disk_limit_gb" {
  description = "Upper bound for automatic storage growth in GB (required by tools/cost-guard.py). 0 = 20 GB (stage) or 50 GB (prod)."
  type        = number
  default     = 0
}

variable "db_deletion_protection" {
  description = "Prevent accidental deletion in both Terraform and the Cloud SQL API."
  type        = bool
  default     = true
}

variable "db_app_user" {
  description = "Application PostgreSQL role name. Its password is set out of band via gcloud and stored in Secret Manager, never in Terraform state."
  type        = string
  default     = "grocery_app"
}

# ---- Cloud Run services & jobs -------------------------------------------------------------------------------------

variable "api_image" {
  description = "Initial container image for grocery-hub-channel-api before Cloud Build deploys a real revision."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "gateway_image" {
  description = "Initial container image for grocery-hub-dummy-gateway (stage only)."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "assistant_image" {
  description = "Initial container image for grocery-hub-assistant."
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "api_min_instances" {
  description = "Minimum Cloud Run instances for the API. Must be 0 on stage. Prod uses 1 (requires COST_GUARD_ALLOW=run-always-on)."
  type        = number
  default     = 0
  validation {
    condition     = var.api_min_instances >= 0 && var.api_min_instances <= 2
    error_message = "api_min_instances must be between 0 and 2."
  }
}

variable "api_max_instances" {
  description = "Maximum Cloud Run instances for the API (0 = 2 on stage, 4 on prod; capped at 10 by cost-guard)."
  type        = number
  default     = 0
  validation {
    condition     = var.api_max_instances >= 0 && var.api_max_instances <= 10
    error_message = "api_max_instances must be 0 (auto) or between 1 and 10."
  }
}

variable "enable_dummy_gateway" {
  description = "Deploy grocery-hub-dummy-gateway. Null = true on stage, false on prod (prod uses Cashfree)."
  type        = bool
  default     = null
}

variable "mount_secrets" {
  description = "Mount Secret Manager secrets into Cloud Run services/jobs. Set false only on the very first bootstrap apply before secret versions have been added out of band."
  type        = bool
  default     = true
}

variable "storefront_platform_domains" {
  description = "Value for STOREFRONT_PLATFORM_DOMAINS on the API (e.g. web.app or shop-stage.example.com)."
  type        = string
  default     = "web.app"
}

variable "cors_allowed_origin_patterns" {
  description = "Exact allowed CORS origins/patterns for the console and storefronts in this environment."
  type        = string
  default     = "https://groceryhub-stage-ops.web.app,https://groceryhub-stage-dakshin-basket.web.app,https://groceryhub-stage-principal.web.app"
}

variable "media_public_base_url" {
  description = "Public CDN or Cloud Storage URL for processed catalog images (APP_MEDIA_PUBLIC_BASE_URL)."
  type        = string
  default     = "https://storage.googleapis.com/groceryhub-channel-media"
}

variable "assistant_model" {
  description = "Anthropic model ID used by the read-only console assistant (AGENT_MODEL)."
  type        = string
  default     = "claude-sonnet-4-5"
}

# ---- Pub/Sub -------------------------------------------------------------------------------------------------------

variable "topic_prefix" {
  description = "Optional Pub/Sub topic prefix."
  type        = string
  default     = ""
}

variable "enable_media_topics" {
  description = "Create media ingest/processed/dead-letter topics in this project. Set false if the API publishes to the shared groceryhub-channel project instead."
  type        = bool
  default     = true
}

# ---- Firebase Hosting & Cloud Build triggers -----------------------------------------------------------------------

variable "create_firebase_sites" {
  description = "Provision Firebase Hosting sites (ops console + one site per tenant in stage_tenants)."
  type        = bool
  default     = false
}

variable "tenant_slugs" {
  description = "Tenant slugs that receive dedicated Firebase Hosting storefront sites."
  type        = list(string)
  default     = ["dakshin-basket", "grocery-hub-principal"]
}

variable "create_cloudbuild_triggers" {
  description = "Create Cloud Build GitHub triggers (enable once the Cloud Build GitHub App connection is linked in this project)."
  type        = bool
  default     = false
}

variable "github_owner" {
  description = "GitHub repository owner for Cloud Build triggers."
  type        = string
  default     = "askcgan"
}

