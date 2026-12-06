variable "aws_region" {
  type    = string
  default = "eu-central-1"
}

variable "gcp_project_id" {
  type        = string
  description = "Google Cloud proje ID'si"
}

variable "gcp_region" {
  type    = string
  default = "europe-west3"
}

variable "github_owner" {
  type        = string
  description = "GitHub kullanici adi (ornek: canresul07)"
}

variable "github_repo" {
  type        = string
  default     = "notedrop"
  description = "GitHub repo adi"
}

variable "extra_redirect_uris" {
  type        = list(string)
  default     = []
  description = "Entra SPA redirect URI listesine eklenecek ek adresler (opsiyonel)"
}

variable "github_sub_prefix" {
  type        = string
  default     = ""
  description = "GitHub OIDC sub on eki (immutable bicim), ornek: repo:owner@123/repo@456. Bos = sadece eski bicim."
}
