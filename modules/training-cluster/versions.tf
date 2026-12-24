terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
    kubernetes = {
      source                = "hashicorp/kubernetes"
      version               = "~> 3.6"
      configuration_aliases = [kubernetes.local]
    }
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.72"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.4"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.3"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.14"
    }
  }
  required_version = ">= 1.5.0"
}
