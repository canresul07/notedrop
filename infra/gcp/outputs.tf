output "web_bucket" {
  value = google_storage_bucket.web.name
}

output "web_url" {
  value = "https://storage.googleapis.com/${google_storage_bucket.web.name}/index.html"
}

output "share_secret_name" {
  value = "projects/${data.google_project.this.number}/secrets/${google_secret_manager_secret.share_key.secret_id}"
}

output "wif_audience" {
  value = "//iam.googleapis.com/${google_iam_workload_identity_pool_provider.aws.name}"
}
