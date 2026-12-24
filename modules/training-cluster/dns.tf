
provider "cloudflare" { # using tf env vars
  api_token = var.cloudflare_api_token
}

// IPv4 "K8S API for Training Cluster ${var.cluster_name}"
resource "cloudflare_dns_record" "api_a_record" {
  zone_id = var.cloudflare_zone_id
  name    = local.api_hostname # cloudflare v5 expects the FQDN
  content = hcloud_load_balancer.lb.ipv4
  type    = "A"
  ttl     = 3600
  proxied = false
}

// IPv6 "K8S API for Training Cluster ${var.cluster_name}"

resource "cloudflare_dns_record" "api_aaaa_record" {
  zone_id = var.cloudflare_zone_id
  name    = local.api_hostname # cloudflare v5 expects the FQDN
  content = hcloud_load_balancer.lb.ipv6
  type    = "AAAA"
  ttl     = 3600
  proxied = false
}



resource "kubernetes_namespace_v1" "cert_manager" {

  provider = kubernetes.local

  # Argo CD also manages this namespace (tracking annotation, labels); don't fight over metadata.
  lifecycle {
    ignore_changes = [metadata[0].labels, metadata[0].annotations]
  }

  depends_on = [
    null_resource.wait_for_k8s_api
  ]
  metadata {
    name = "cert-manager"
  }
}

# Cloudflare token for cert-manager DNS-01; Kyverno clones it into the external-dns namespace
resource "kubernetes_secret_v1" "cloudflare_api_token_secret" {

  provider = kubernetes.local
  metadata {
    name      = "cloudflare-api-token-secret"
    namespace = kubernetes_namespace_v1.cert_manager.metadata.0.name
  }
  data = {
    api-token = var.cloudflare_api_token
  }
}


# State migration from cloudflare provider v4 (cloudflare_record) to v5
moved {
  from = cloudflare_record.api_a_record
  to   = cloudflare_dns_record.api_a_record
}

moved {
  from = cloudflare_record.api_aaaa_record
  to   = cloudflare_dns_record.api_aaaa_record
}
