# Billing budget, Cloud Logging exclusions, Uptime check, and Cloud Monitoring alert policies (Tasks 1.1 & 1.8).

locals {
  api_host = replace(replace(google_cloud_run_v2_service.api.uri, "https://", ""), "/", "")
}

# ---- Email notification channels -----------------------------------------------------------------------------------

resource "google_monitoring_notification_channel" "email" {
  for_each     = toset(var.alert_emails)
  display_name = "Grocery Hub ${var.environment} alert (${each.value})"
  type         = "email"
  labels = {
    email_address = each.value
  }
  depends_on = [google_project_service.apis]
}

# ---- Billing budget (about $35 / ₹3000 on stage, in the billing account currency, alerts at 50%, 90%, 100%) -------------------------------------------------------

resource "google_billing_budget" "project" {
  count           = var.enable_billing_budget ? 1 : 0
  billing_account = var.billing_account_id
  display_name    = "grocery-hub-${var.environment}-monthly-budget"

  budget_filter {
    projects               = ["projects/${data.google_project.this.number}"]
    credit_types_treatment = "INCLUDE_ALL_CREDITS"
    calendar_period        = "MONTH"
  }

  amount {
    specified_amount {
      currency_code = local.budget_currency
      units         = tostring(local.budget_amount)
    }
  }

  threshold_rules {
    threshold_percent = 0.5
    spend_basis       = "CURRENT_SPEND"
  }
  threshold_rules {
    threshold_percent = 0.9
    spend_basis       = "CURRENT_SPEND"
  }
  threshold_rules {
    threshold_percent = 1.0
    spend_basis       = "CURRENT_SPEND"
  }

  dynamic "all_updates_rule" {
    for_each = length(var.alert_emails) > 0 ? [1] : []
    content {
      monitoring_notification_channels = [for ch in google_monitoring_notification_channel.email : ch.id]
      disable_default_iam_recipients   = false
    }
  }

  depends_on = [google_project_service.apis]
}

# ---- Cloud Logging: exclude noisy /actuator/health request logs (Deployment Plan §4.5) -----------------------------

resource "google_logging_project_exclusion" "exclude_health_checks" {
  name        = "exclude-cloud-run-health-checks"
  description = "Drop HTTP 200 Cloud Run health-check request logs to stay well within the 50 GB free tier."
  filter      = "resource.type=\"cloud_run_revision\" AND logName:\"run.googleapis.com%2Frequests\" AND httpRequest.requestUrl:\"/actuator/health\" AND httpRequest.status=200"
  depends_on  = [google_project_service.apis]
}

# ---- Uptime check on /actuator/health ------------------------------------------------------------------------------

resource "google_monitoring_uptime_check_config" "api_health" {
  display_name = "grocery-hub-api-${var.environment}-health"
  timeout      = "10s"
  period       = "300s"

  http_check {
    path           = "/actuator/health"
    port           = 443
    use_ssl        = true
    validate_ssl   = true
    request_method = "GET"
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = local.api_host
    }
  }

  depends_on = [google_project_service.apis]
}

# ---- Alert Policy 1: API 5xx error rate over 5% for 5 minutes (Task 1.8) -------------------------------------------

resource "google_monitoring_alert_policy" "api_5xx_rate" {
  display_name          = "Grocery Hub API (${var.environment}) — 5xx rate > 5% for 5m"
  combiner              = "OR"
  notification_channels = [for ch in google_monitoring_notification_channel.email : ch.name]

  conditions {
    display_name = "Cloud Run 5xx response ratio > 5%"
    condition_threshold {
      filter             = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${google_cloud_run_v2_service.api.name}\" AND metric.type = \"run.googleapis.com/request_count\" AND metric.labels.response_code_class = \"5xx\""
      denominator_filter = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${google_cloud_run_v2_service.api.name}\" AND metric.type = \"run.googleapis.com/request_count\""
      duration           = "300s"
      comparison         = "COMPARISON_GT"
      threshold_value    = 0.05

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"
      }
      denominator_aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"
      }
    }
  }

  depends_on = [google_project_service.apis]
}

# ---- Alert Policy 2: Flyway migration Cloud Run job execution failed (Task 1.8) ------------------------------------

resource "google_monitoring_alert_policy" "migrate_job_failed" {
  display_name          = "Grocery Hub API (${var.environment}) — api-migrate job failed"
  combiner              = "OR"
  notification_channels = [for ch in google_monitoring_notification_channel.email : ch.name]

  conditions {
    display_name = "api-migrate failed execution count > 0"
    condition_threshold {
      filter          = "resource.type = \"cloud_run_job\" AND resource.labels.job_name = \"${google_cloud_run_v2_job.api_migrate.name}\" AND metric.type = \"run.googleapis.com/job/completed_execution_count\" AND metric.labels.result = \"failed\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = 0

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
      }
    }
  }

  depends_on = [google_project_service.apis]
}

