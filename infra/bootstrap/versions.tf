terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # Ilk apply'da state yereldedir (state bucket henuz yok).
  # Sonra backend.tf.example -> backend.tf yapilip
  # "terraform init -migrate-state" ile S3'e tasinir.
}

provider "aws" {
  region = var.aws_region
  default_tags {
    tags = { Project = "notedrop", Stack = "bootstrap", ManagedBy = "terraform" }
  }
}

provider "google" {
  project = var.gcp_project_id
  region  = var.gcp_region
}

# Microsoft Entra ID: "az login --allow-no-subscriptions" ile giris yapilan
# tenant kullanilir (Azure aboneligi gerekmez).
provider "azuread" {}
