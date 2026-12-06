variable "gcp_project_id" {
  type = string
}

variable "gcp_region" {
  type    = string
  default = "europe-west3" # Frankfurt (AWS tarafi da Frankfurt'ta)
}

variable "aws_account_id" {
  type        = string
  description = "API Lambda'sinin calistigi AWS hesabi (Google'a federasyon icin)"
}

variable "api_lambda_role_name" {
  type    = string
  default = "notedrop-api-lambda"
}
