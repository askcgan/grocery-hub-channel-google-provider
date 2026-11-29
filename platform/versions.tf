terraform {
  required_version = ">= 1.6"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 8.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 6.0, < 8.0"
    }
  }
  # Remote state lives in gs://<project>-tfstate, created by scripts/bootstrap.sh.
  # scripts/plan.sh passes -backend-config="bucket=<project>-tfstate".
  backend "gcs" {
    prefix = "platform"
  }
}

provider "google" {
  project               = var.project_id
  region                = var.region
  billing_project       = var.project_id
  user_project_override = true
  default_labels = {
    app        = "grocery-hub-channel"
    stack      = "platform"
    env        = var.environment
    managed-by = "terraform"
  }
}

provider "google-beta" {
  project               = var.project_id
  region                = var.region
  billing_project       = var.project_id
  user_project_override = true
  default_labels = {
    app        = "grocery-hub-channel"
    stack      = "platform"
    env        = var.environment
    managed-by = "terraform"
  }
}

