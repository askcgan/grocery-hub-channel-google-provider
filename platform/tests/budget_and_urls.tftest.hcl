# Budget currency defaults (review finding P1-8) and the API URL used for GATEWAY_CALLBACK_URL (review finding P1-5).
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "123456789" }
  }
}
mock_provider "google-beta" {}

variables {
  project_id                     = "groceryhub-stage"
  environment                    = "stage"
  acknowledge_billable_resources = true
  billing_account_id             = "01117C-63500F-CD5FD5"
}

run "inr_stage_default" {
  command = plan
  variables {
    budget_currency_code = "inr"
  }
  assert {
    condition     = local.budget_amount == 3000 && local.budget_currency == "INR"
    error_message = "INR stage budget should default to 3000."
  }
  assert {
    condition     = local.api_url == "https://grocery-hub-channel-api-123456789.asia-south1.run.app"
    error_message = "API URL should be the deterministic Cloud Run URL, got ${local.api_url}."
  }
}

run "usd_prod_default" {
  command = plan
  variables {
    budget_currency_code = "USD"
    environment          = "prod"
  }
  assert {
    condition     = local.budget_amount == 230
    error_message = "USD prod budget should default to 230."
  }
}

run "unsupported_currency_rejected" {
  command = plan
  variables {
    budget_currency_code = "EUR"
  }
  expect_failures = [var.budget_currency_code]
}
