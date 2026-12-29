variable "hcloud_api_token" {
  type        = string
  sensitive   = true
  description = "Hetzner Cloud API Token"
}

variable "cloudflare_api_token" {
  description = "API key for your Cloudflare account"
  type        = string
  sensitive   = true
}

variable "cloudflare_zone_id" {
  description = "Cloudflare Zone ID for the DNS records"
  type        = string
}

variable "location" {
  type        = string
  default     = "nbg1"
  description = "Hetzner location"
}

variable "cluster_name" {
  type        = string
  default     = "training"
  description = "The name for the cluster to be created. This is used also used in the DNS Name, or VM Hostname"

  validation {
    condition     = can(regex("^(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\\-]*[a-zA-Z0-9])\\.)*([A-Za-z0-9]|[A-Za-z0-9][A-Za-z0-9\\-]*[A-Za-z0-9])$", var.cluster_name))
    error_message = "cluster_name must be a valid hostname"
  }
}

variable "cluster_domain" {
  type        = string
  description = "common subdomain for all cluster"
  default     = "cluster.songlaa.com"
}

variable "rke2_version" {
  description = "Version of rke2 to install"
  type        = string
  default     = "v1.37.4+rke2r1"
}

variable "network" {
  type        = string
  default     = "10.0.0.0/8"
  description = "network to use"
}
variable "subnetwork" {
  type        = string
  default     = "10.0.0.0/24"
  description = "subnetwork to use"
}
variable "networkzone" {
  type        = string
  default     = "eu-central"
  description = "hetzner netzwork zone"
}

variable "internalbalancerip" {
  type        = string
  default     = "10.0.0.2"
  description = "IP to use for control plane loadbalancer"
}
variable "lb_type" {
  type        = string
  default     = "lb11"
  description = "Load balancer type"
}


variable "controlplane_type" {
  type        = string
  default     = "cx33" #cx33 4cpu/8gbRAM
  description = "machine type to use for the controlplanes"
}

variable "worker_type" {
  type        = string
  default     = "cx43" #cx43 4cpu/16gbRAM
  description = "machine type to use for the worker"
}

variable "user_vm_node_type" {
  type        = string
  default     = "cx23" #cx23 2cpu/4 GB use cpx12 in singapore
  description = "machine type to use for the vm"
}

variable "node_image_type" {
  type        = string
  default     = "ubuntu-24.04"
  description = "Image Type for all Nodes"
}

variable "controlplane_count" {
  default     = 3
  description = "Count of rke2 servers"

  validation {
    condition     = var.controlplane_count == 3
    error_message = "You must have 3 control-plane nodes."
  }
}

variable "worker_count" {
  default     = 3
  description = "Count of rke2 workers"

  validation {
    condition     = var.worker_count >= 1
    error_message = "You must have at least 1 worker nodes."
  }
}

variable "letsencrypt_email" {
  type    = string
  default = "gabriel@songlaa.com"
}


variable "extra_ssh_keys" {
  type        = list(any)
  default     = []
  description = "Extra ssh keys to inject into vm's"
}
variable "k8s-cluster-cidr" {
  default = "10.244.0.0/16"
}


variable "count-students" {
  type    = number
  default = 0
}

variable "studentname-prefix" {
  type    = string
  default = "user"
}

variable "user-vms-enabled" {
  description = "Deploy a VM for each User"
  type        = bool
  default     = false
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

variable "webshell-rbac-enabled" {
  description = "Deploy RBAC to access Kubernetes Cluster for each student"
  type        = bool
  default     = true
}


variable "webshell-settings" {
  type = object({
    version                  = string
    dind-enabled             = bool
    dind-image-tag           = string
    ide-persistence-enabled  = bool
    dind-persistence-enabled = bool
    webshell-rbac-enabled    = bool
    dind-rootless            = bool
    dind_resources = object({
      limits = optional(object({
        memory = optional(string, null)
        cpu    = optional(string, null)
      }))
      requests = optional(object({
        memory = optional(string, null)
        cpu    = optional(string, null)
      }))
    })
    ide_resources = object({
      limits = optional(object({
        memory = optional(string, null)
        cpu    = optional(string, null)
      }))
      requests = optional(object({
        memory = optional(string, null)
        cpu    = optional(string, null)
      }))
    })
  })

  default = {
    version                  = "0.7.2"
    dind-enabled             = true
    dind-image-tag           = "29.10.2-dind-rootless"
    ide-persistence-enabled  = true
    dind-persistence-enabled = true
    webshell-rbac-enabled    = true
    dind-rootless            = true

    dind_resources = {
      limits = {
        memory = "1Gi"
      }

      requests = {
        cpu    = "50m"
        memory = "100Mi"
      }
    }
    ide_resources = {
      requests = {
        cpu    = "750m"
        memory = "1Gi"
      }
    }
  }
}

variable "cluster_admin" {
  type        = list(any)
  default     = []
  description = "user with cluster-admin permissions"
}

variable "first_install" {
  type        = bool
  default     = true
  description = "Indicate if this is the very first installation. RKE2 needs to handle the first controlplane node special when its the initial installation"
}


variable "wildcard_tls_backup" {
  type        = string
  default     = ""
  sensitive   = true
  description = "JSON backup of the songlaa-wildcard secret (kubectl get secret -o json). If set, the secret is restored before cert-manager starts, so no new Let's Encrypt certificate is requested."
}

variable "ai" {
  description = "Shared LLM (Ollama, namespace ai) for the AI labs: enabled deploys it and configures the webshells, node creates the AI node (delete it with node = false while it is not needed)"
  type = object({
    enabled   = optional(bool, false)
    node      = optional(bool, true)
    node_type = optional(string, "cpx62")
  })
  default = {}
}
