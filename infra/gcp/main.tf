data "google_project" "this" {}

resource "random_id" "suffix" {
  byte_length = 2
}

# ---------------------------------------------------------------------------
# Frontend hosting: Cloud Storage statik site
# https://storage.googleapis.com/<bucket>/index.html
# Bu bucket bilerek herkese acik (sadece HTML/JS/CSS). Kullanici dosyalari
# ise AWS'deki PRIVATE S3 bucket'ta durur.
# ---------------------------------------------------------------------------
resource "google_storage_bucket" "web" {
  name                        = "notedrop-web-${var.gcp_project_id}"
  location                    = "EU"
  force_destroy               = true
  uniform_bucket_level_access = true
  public_access_prevention    = "inherited"

  website {
    main_page_suffix = "index.html"
  }
}

resource "google_storage_bucket_iam_member" "web_public" {
  bucket = google_storage_bucket.web.name
  role   = "roles/storage.objectViewer"
  member = "allUsers"
}

# ---------------------------------------------------------------------------
# Secrets: Google Secret Manager
# Paylasim linklerini imzalayan anahtar. Deger "ephemeral" uretilir ve
# write-only argumanla yazilir: Terraform state'ine ve plan'a HIC girmez.
# ---------------------------------------------------------------------------
ephemeral "random_password" "share_key" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "share_key" {
  secret_id = "notedrop-share-signing-key"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "share_key" {
  secret                 = google_secret_manager_secret.share_key.id
  secret_data_wo         = ephemeral.random_password.share_key.result
  secret_data_wo_version = 1 # anahtari yenilemek icin 2 yap
}

# ---------------------------------------------------------------------------
# Iki bulut arasi kopru: AWS Lambda -> Google (Workload Identity Federation)
# AWS'deki "notedrop-api-lambda" rolu, kendi AWS kimligini gostererek Google'dan
# kisa omurlu token alir ve SADECE bu secret'i okuyabilir. Anahtar dosyasi yok.
# ---------------------------------------------------------------------------
resource "google_iam_workload_identity_pool" "aws" {
  workload_identity_pool_id = "notedrop-aws-${random_id.suffix.hex}"
  display_name              = "NoteDrop AWS Lambda"
}

resource "google_iam_workload_identity_pool_provider" "aws" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.aws.workload_identity_pool_id
  workload_identity_pool_provider_id = "aws-account"
  display_name                       = "AWS account"

  attribute_mapping = {
    "google.subject"     = "assertion.arn"
    "attribute.aws_role" = "assertion.arn.contains('assumed-role') ? assertion.arn.extract('{account_arn}assumed-role/') + 'assumed-role/' + assertion.arn.extract('assumed-role/{role_name}/') : assertion.arn"
  }

  aws {
    account_id = var.aws_account_id
  }
}

resource "google_secret_manager_secret_iam_member" "lambda_reader" {
  secret_id = google_secret_manager_secret.share_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.aws.name}/attribute.aws_role/arn:aws:sts::${var.aws_account_id}:assumed-role/${var.api_lambda_role_name}"
}
