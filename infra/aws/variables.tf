variable "aws_region" {
  type    = string
  default = "eu-central-1"
}

variable "entra_tenant_id" {
  type        = string
  description = "Microsoft Entra tenant ID (JWT issuer icin)"
}

variable "entra_client_id" {
  type        = string
  description = "Entra uygulama (client) ID - JWT audience"
}

variable "allowed_origins" {
  type        = list(string)
  description = "CORS icin izinli frontend adresleri (Google Cloud Storage sitesi + localhost)"
  default     = ["https://storage.googleapis.com", "http://localhost:5500"]
}

variable "gcp_wif_audience" {
  type        = string
  description = "Google Workload Identity Federation provider (gcp stack ciktisi wif_audience)"
}

variable "gcp_secret_name" {
  type        = string
  description = "Google Secret Manager secret adi (gcp stack ciktisi share_secret_name)"
}

variable "api_package_dir" {
  type        = string
  description = "API Lambda paketi (kod + pip bagimliliklari). CI'da build/api olarak uretilir."
  default     = "../../build/api"
}

variable "max_upload_bytes" {
  type    = number
  default = 10485760 # 10 MB
}
