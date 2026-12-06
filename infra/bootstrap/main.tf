# Bootstrap: pipeline'in calismasi icin gereken "tavuk-yumurta" kaynaklari.
# Bu stack bir kez, yerelde (kendi bilgisayarindan) apply edilir.

data "aws_caller_identity" "current" {}
data "azuread_client_config" "current" {}

locals {
  repo = "${var.github_owner}/${var.github_repo}"
  # GitHub yeni repolarda "sub" claim'ini sabit ID'li bicimde gonderiyor:
  # repo:<owner>@<owner_id>/<repo>@<repo_id>:... Iki bicim de kabul edilir.
  sub_prefixes = compact(["repo:${local.repo}", var.github_sub_prefix])
  sub_main     = [for p in local.sub_prefixes : "${p}:ref:refs/heads/main"]
  sub_pr       = [for p in local.sub_prefixes : "${p}:pull_request"]
  state_bucket = "notedrop-tfstate-${data.aws_caller_identity.current.account_id}"
  # gcp stack'teki bucket ile ayni formul: adres onceden bilindigi icin
  # Entra redirect URI tek seferde dogru kaydedilir.
  web_url = "https://storage.googleapis.com/notedrop-web-${var.gcp_project_id}/index.html"
}

# ===========================================================================
# AWS
# ===========================================================================

# Terraform remote state bucket (uc stack'in state'i burada)
resource "aws_s3_bucket" "tfstate" {
  bucket        = local.state_bucket
  force_destroy = true # proje sonunda temizlik icin
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket                  = aws_s3_bucket.tfstate.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# GitHub Actions OIDC (uzun omurlu access key YOK)
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "trust_plan" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = concat(local.sub_pr, local.sub_main)
    }
  }
}

data "aws_iam_policy_document" "trust_apply" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    # Sadece main branch'e yapilan push/dispatch bu rolu alabilir.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.sub_main
    }
  }
}

# PR'larda sadece "terraform plan": okuma yetkisi + state bucket'a erisim.
resource "aws_iam_role" "plan" {
  name               = "notedrop-github-plan"
  assume_role_policy = data.aws_iam_policy_document.trust_plan.json
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "state_rw" {
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.tfstate.arn]
  }
  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/*"]
  }
}

resource "aws_iam_role_policy" "plan_state" {
  name   = "tfstate-rw"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.state_rw.json
}

# main'e merge -> apply. Kaynak turleri cok oldugu icin AdministratorAccess;
# rol sadece main branch'ten alinabildigi icin risk sinirli (README'de gerekce var).
resource "aws_iam_role" "apply" {
  name               = "notedrop-github-apply"
  assume_role_policy = data.aws_iam_policy_document.trust_apply.json
}

resource "aws_iam_role_policy_attachment" "apply_admin" {
  role       = aws_iam_role.apply.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# ===========================================================================
# Google Cloud
# ===========================================================================

resource "google_project_service" "apis" {
  for_each = toset([
    "cloudresourcemanager.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
    "secretmanager.googleapis.com",
    "storage.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}

resource "random_id" "pool" {
  byte_length = 2
}

# GitHub Actions -> Google (Workload Identity Federation, anahtar dosyasi YOK)
resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github-${random_id.pool.hex}"
  display_name              = "GitHub Actions"
  depends_on                = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
    "attribute.ref"        = "assertion.ref"
  }
  # Sadece bu repo token alabilir.
  attribute_condition = "assertion.repository == '${local.repo}'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

# PR plan'i icin salt-okur hesap
resource "google_service_account" "plan" {
  account_id   = "notedrop-gh-plan"
  display_name = "GitHub Actions - terraform plan"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "plan" {
  for_each = toset([
    "roles/viewer",
    "roles/iam.securityReviewer",
    "roles/secretmanager.viewer",
  ])
  project = var.gcp_project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.plan.email}"
}

resource "google_service_account_iam_member" "plan_wif" {
  service_account_id = google_service_account.plan.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${local.repo}"
}

# main'den apply icin yetkili hesap (sadece main branch alabilir)
resource "google_service_account" "apply" {
  account_id   = "notedrop-gh-apply"
  display_name = "GitHub Actions - terraform apply"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "apply_owner" {
  project = var.gcp_project_id
  role    = "roles/owner"
  member  = "serviceAccount:${google_service_account.apply.email}"
}

resource "google_service_account_iam_member" "apply_wif" {
  service_account_id = google_service_account.apply.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.ref/refs/heads/main"
}

# ===========================================================================
# Microsoft Entra ID: uygulama kaydi (kullanici girisi icin)
# ===========================================================================
resource "azuread_application" "web" {
  display_name     = "NoteDrop"
  sign_in_audience = "AzureADMyOrg" # sadece kendi tenant'in
  owners           = [data.azuread_client_config.current.object_id]

  single_page_application {
    redirect_uris = concat([
      local.web_url,
      "http://localhost:5500/",
      "http://localhost:5500/index.html",
    ], var.extra_redirect_uris)
  }
}

resource "azuread_service_principal" "web" {
  client_id = azuread_application.web.client_id
  owners    = [data.azuread_client_config.current.object_id]
}
