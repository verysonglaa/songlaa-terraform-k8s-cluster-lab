# Restore the wildcard certificate from a previous cluster before Argo CD deploys cert-manager.
# cert-manager accepts a valid secret with matching issuer annotations and only renews it when it
# is due, which keeps cluster rebuilds within the Let's Encrypt rate limits.
locals {
  wildcard_backup = var.wildcard_tls_backup == "" ? null : jsondecode(var.wildcard_tls_backup)
}

resource "kubernetes_secret_v1" "wildcard_restore" {
  count    = local.wildcard_backup == null ? 0 : 1
  provider = kubernetes.local

  metadata {
    name      = "songlaa-wildcard"
    namespace = kubernetes_namespace_v1.cert_manager.metadata.0.name
    annotations = {
      for k, v in try(local.wildcard_backup.metadata.annotations, {}) : k => v if startswith(k, "cert-manager.io/")
    }
    labels = {
      for k, v in try(local.wildcard_backup.metadata.labels, {}) : k => v if startswith(k, "controller.cert-manager.io/")
    }
  }
  type        = "kubernetes.io/tls"
  binary_data = { for k, v in local.wildcard_backup.data : k => v if contains(["tls.crt", "tls.key", "ca.crt"], k) }

  # cert-manager owns the secret from now on (renewals)
  lifecycle {
    ignore_changes = all
  }
}
