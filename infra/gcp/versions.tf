terraform {
  required_version = ">= 1.11"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # Iki bulutun state'i tek yerde: AWS S3 (bucket -backend-config ile verilir).
  backend "s3" {
    key          = "gcp/terraform.tfstate"
    region       = "eu-central-1"
    encrypt      = true
    use_lockfile = true
  }
}

# Pipeline'da kimlik google-github-actions/auth (OIDC, Workload Identity Federation)
# ile gelir. Hicbir JSON anahtar dosyasi kullanilmaz.
provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
}
