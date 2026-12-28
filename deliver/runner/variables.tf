variable "hcloud_api_token" {
  type      = string
  sensitive = true
}

variable "cloudflare_api_token" {
  type      = string
  sensitive = true
}

variable "cloudflare_zone_id" {
  type = string
}

variable "hostname" {
  type        = string
  default     = "runner.training.cluster.songlaa.com"
  description = "FQDN of the runner, must be below *.training.cluster.songlaa.com (excluded from TLS inspection)"
}

variable "location" {
  type        = string
  default     = "nbg1"
  description = "Hetzner location of the runner (independent of the lab location)"
}

variable "server_type" {
  type    = string
  default = "cpx22" # 2 vCPU / 4 GB
}

variable "image" {
  type    = string
  default = "ubuntu-24.04"
}

variable "ssh_public_key_files" {
  type        = list(string)
  default     = ["~/.ssh/id_ed25519.pub", "~/.ssh/songlaa_runner_agent.pub"]
  description = "Public keys allowed to log in as user runner (personal key + Copilot agent key)"
}

variable "allowed_source_ips" {
  type        = list(string)
  description = "CIDRs allowed to reach code-server/SSH on 443 (e.g. your egress/proxy IP). Set via TF_VAR_allowed_source_ips in lab.env, never commit it."

  validation {
    condition     = length(var.allowed_source_ips) > 0
    error_message = "At least one source CIDR is required."
  }
}

variable "letsencrypt_email" {
  type    = string
  default = "gabriel@songlaa.com"
}

variable "letsencrypt_backup_file" {
  type        = string
  default     = "~/.config/songlaa/certs/runner-letsencrypt.tgz"
  description = "certbot backup of a previous runner (written by deliver/backup-certs.sh). If it exists, a new runner reuses its certificate."
}
