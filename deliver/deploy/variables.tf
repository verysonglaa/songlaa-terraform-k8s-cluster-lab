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

variable "user-vms-enabled" {
  type    = bool
  default = false
}

variable "user-vms-unattached-enabled" {
  description = "Deploy free floating VMs next to the cluster"
  type        = bool
  default     = false
}

variable "user-vms-unattached-count" {
  description = "Deploy free floating VMs next to the cluster"
  type        = number
  default     = 0
}

variable "count-students" {
  description = "Number of students for the training cluster sizing"
  type        = number
  default     = 3
}

variable "worker_count" {
  description = "Number of worker nodes in the training cluster, a minimum of 3 is required"
  type        = number
  default     = 3
}

variable "location" {
  type        = string
  default     = "sin"
  description = "Hetzner location: sin (Singapore) as default, nbg1 for Nuremberg"
}

variable "networkzone" {
  type        = string
  default     = "ap-southeast" # must match the location (eu-central for nbg1)
  description = "Hetzner networkzone: ap-southeast for Singapore, eu-central for nbg1"
}

variable "dind-rootless" {
  description = "Use rootless dind image for webshell"
  type        = bool
  default     = true
}

variable "dind-enabled" {
  description = "Enable dind for webshell, set to false for plain kubernetes trainings"
  type        = bool
  default     = true
}

variable "dind-persistence-enabled" {
  description = "Enable dind persistence for webshell, set to false for rootless dind trainings"
  type        = bool
  default     = true
}

variable "controlplane_type" {
  type        = string
  default     = "cpx32" # 4 vCPU/8 GB, available in sin and nbg1
  description = "machine type to use for the controlplanes"
}

variable "worker_type" {
  type        = string
  default     = "cpx42" # 8 vCPU/16 GB, available in sin and nbg1
  description = "machine type to use for the worker"
}

variable "user_vm_node_type" {
  type        = string
  default     = "cpx12" # 1 vCPU/2 GB, available in sin and nbg1
  description = "machine type to use for the vm"
}

variable "wildcard_tls_backup" {
  type        = string
  default     = ""
  sensitive   = true
  description = "JSON backup of the wildcard certificate secret, set by deploy.sh (TF_VAR_wildcard_tls_backup)"
}

variable "ai_enabled" {
  type        = bool
  default     = false
  description = "shared LLM (Ollama) for the AI labs and its configuration in the webshells"
}

variable "ai_node" {
  type        = bool
  default     = true
  description = "AI node of the shared LLM (with ai_enabled), set to false to delete it while it is not needed"
}

variable "ai_node_type" {
  type        = string
  default     = "cpx62" # 16 vCPU/32 GB, available in sin and nbg1
  description = "machine type of the AI node"
}
