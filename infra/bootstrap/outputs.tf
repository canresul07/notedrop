# Bu ciktilar GitHub repo "Variables" kismina girilir (Secrets degil, hicbiri gizli degil).
output "AWS_PLAN_ROLE_ARN" {
  value = aws_iam_role.plan.arn
}

output "AWS_APPLY_ROLE_ARN" {
  value = aws_iam_role.apply.arn
}

output "AWS_ACCOUNT_ID" {
  value = data.aws_caller_identity.current.account_id
}

output "TF_STATE_BUCKET" {
  value = aws_s3_bucket.tfstate.bucket
}

output "GCP_PROJECT_ID" {
  value = var.gcp_project_id
}

output "GCP_WIF_PROVIDER" {
  value = google_iam_workload_identity_pool_provider.github.name
}

output "GCP_PLAN_SA" {
  value = google_service_account.plan.email
}

output "GCP_APPLY_SA" {
  value = google_service_account.apply.email
}

output "ENTRA_CLIENT_ID" {
  value = azuread_application.web.client_id
}

output "ENTRA_TENANT_ID" {
  value = data.azuread_client_config.current.tenant_id
}

output "WEB_URL" {
  value = local.web_url
}
