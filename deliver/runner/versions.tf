terraform {
  required_providers {
    hcloud = {
      source = "hetznercloud/hcloud"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4.50.0"
    }
    random = {
      source = "hashicorp/random"
    }
  }

  required_version = ">= 1.5.0"
}
