provider "hcloud" {
  token = var.hcloud_api_token
}

provider "cloudflare" {
  api_token = var.cloudflare_api_token
}

resource "random_password" "code_server" {
  length  = 24
  special = false
}

locals {
  ssh_public_keys = [for f in var.ssh_public_key_files : trimspace(file(pathexpand(f)))]
}

resource "hcloud_ssh_key" "runner" {
  name       = "runner-admin"
  public_key = local.ssh_public_keys[0]
}

resource "hcloud_firewall" "runner" {
  name = "runner"

  # HAProxy (code-server + SSH-in-TLS), restricted. SSH (22) and HTTP (80) stay closed; certs use DNS-01.
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "443"
    source_ips = var.allowed_source_ips
  }

  rule {
    direction  = "in"
    protocol   = "icmp"
    source_ips = var.allowed_source_ips
  }
}

resource "hcloud_server" "runner" {
  name         = "runner"
  location     = var.location
  image        = var.image
  server_type  = var.server_type
  ssh_keys     = [hcloud_ssh_key.runner.id]
  firewall_ids = [hcloud_firewall.runner.id]

  labels = {
    role = "runner"
  }

  user_data = templatefile("${path.module}/cloudinit.yaml", {
    hostname             = var.hostname
    letsencrypt_email    = var.letsencrypt_email
    ssh_public_keys      = local.ssh_public_keys
    code_server_passwd   = random_password.code_server.result
    cloudflare_api_token = var.cloudflare_api_token
    letsencrypt_backup   = fileexists(pathexpand(var.letsencrypt_backup_file)) ? filebase64(pathexpand(var.letsencrypt_backup_file)) : ""
  })

  lifecycle {
    ignore_changes = [user_data, ssh_keys, image]
  }
}

resource "cloudflare_record" "runner_a" {
  zone_id = var.cloudflare_zone_id
  name    = var.hostname
  content = hcloud_server.runner.ipv4_address
  type    = "A"
  ttl     = 300
  proxied = false
}

resource "cloudflare_record" "runner_aaaa" {
  zone_id = var.cloudflare_zone_id
  name    = var.hostname
  content = hcloud_server.runner.ipv6_address
  type    = "AAAA"
  ttl     = 300
  proxied = false
}
