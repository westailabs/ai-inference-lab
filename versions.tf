# ============================================================
# DESIGN TOPIC: "Managing Terraform versions and providers"
# 
# Key points:
# - Pin provider versions to avoid breaking changes
# - required_version prevents running with incompatible Terraform
# - Backend config separates state from code
# ============================================================

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }

  # Phase 1: Local backend first, migrate to GCS later
  # LAB NOTE: "We start with local state for prototyping, 
  # then migrate to remote state (GCS/S3) for team collaboration"
  # 
  # backend "gcs" {
  #   bucket = "your-gcp-project-id-tfstate"
  #   prefix = "ai-inference-lab"
  # }
}
