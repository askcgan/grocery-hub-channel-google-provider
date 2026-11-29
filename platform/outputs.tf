# Non-sensitive outputs ONLY (Phase 1 Rule 3: zero secret values in Terraform outputs or state).

output "project_id" {
  description = "Google Cloud project ID."
  value       = var.project_id
}

output "environment" {
  description = "Environment name (stage or prod)."
  value       = var.environment
}

output "region" {
  description = "Primary deployment region."
  value       = var.region
}

output "artifact_registry_repository" {
  description = "Docker image repository path."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "db_instance_name" {
  description = "Cloud SQL PostgreSQL 16 instance name."
  value       = google_sql_database_instance.postgres.name
}

output "db_connection_name" {
  description = "Cloud SQL connection name (project:region:instance)."
  value       = google_sql_database_instance.postgres.connection_name
}

output "db_private_ip" {
  description = "Private VPC IPv4 address of the Cloud SQL instance."
  value       = google_sql_database_instance.postgres.private_ip_address
}

output "secret_container_names" {
  description = "Secret Manager secret container IDs (populate values out of band via gcloud secrets versions add)."
  value       = sort(keys(google_secret_manager_secret.secrets))
}

output "service_accounts" {
  description = "Least-privilege service account emails."
  value = {
    api_runtime         = google_service_account.api_runtime.email
    api_migrate         = google_service_account.api_migrate.email
    console_site        = google_service_account.console_site.email
    storefront_site     = google_service_account.storefront_site.email
    assistant_runtime   = google_service_account.assistant_runtime.email
    gateway_runtime     = google_service_account.gateway_runtime.email
    cloudbuild_deployer = google_service_account.cloudbuild_deployer.email
    db_scheduler        = google_service_account.db_scheduler.email
  }
}

output "api_service_url" {
  description = "Cloud Run URL of grocery-hub-channel-api."
  value       = google_cloud_run_v2_service.api.uri
}

output "dummy_gateway_url" {
  description = "Cloud Run URL of grocery-hub-dummy-gateway (stage only)."
  value       = local.gateway_enabled ? google_cloud_run_v2_service.dummy_gateway[0].uri : null
}

output "assistant_service_url" {
  description = "Cloud Run URL of the read-only console assistant."
  value       = google_cloud_run_v2_service.assistant.uri
}

output "firebase_hosting_urls" {
  description = "Default Firebase Hosting site URLs when create_firebase_sites = true."
  value = var.create_firebase_sites ? {
    console     = google_firebase_hosting_site.console[0].default_url
    storefronts = { for k, s in google_firebase_hosting_site.storefronts : k => s.default_url }
  } : null
}

