locals {
  kubernetes_api_ipv4 = hcloud_load_balancer.lb.ipv4
  api_hostname        = "api.${var.cluster_name}.${var.cluster_domain}"

  # Used by Terraform itself (IP, no dependency on DNS).
  kubernetes_api = "https://${hcloud_load_balancer.lb.ipv4}:6443"
  # Handed out to humans: hostname on 443 (works through restrictive corporate networks).
  kubernetes_api_public = "https://${local.api_hostname}:443"

  client_certificate     = tls_locally_signed_cert.admin.cert_pem
  client_key             = tls_private_key.admin.private_key_pem
  cluster_ca_certificate = tls_self_signed_cert.ca["server-ca"].cert_pem

  kubeconfig_raw        = local.kubeconfig_for[local.kubernetes_api]
  kubeconfig_public_raw = local.kubeconfig_for[local.kubernetes_api_public]

  kubeconfig_for = { for server in [local.kubernetes_api, local.kubernetes_api_public] : server => yamlencode({
    apiVersion      = "v1"
    kind            = "Config"
    current-context = var.cluster_name
    clusters = [{
      name = var.cluster_name
      cluster = {
        server                     = server
        certificate-authority-data = base64encode(local.cluster_ca_certificate)
      }
    }]
    users = [{
      name = "${var.cluster_name}-admin"
      user = {
        client-certificate-data = base64encode(local.client_certificate)
        client-key-data         = base64encode(local.client_key)
      }
    }]
    contexts = [{
      name = var.cluster_name
      context = {
        cluster = var.cluster_name
        user    = "${var.cluster_name}-admin"
      }
    }]
  }) }
}

# Waits until the API answers /readyz with our admin client certificate.
resource "null_resource" "wait_for_k8s_api" {

  triggers = {
    k8s_api_ip = hcloud_load_balancer.lb.ipv4
  }
  provisioner "local-exec" {
    command     = <<EOH
set -u
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
printf '%s' "$CA_PEM"   > "$d/ca.crt"
printf '%s' "$CERT_PEM" > "$d/admin.crt"
printf '%s' "$KEY_PEM"  > "$d/admin.key"
for i in $(seq 1 180); do
  curl -sf -m 10 --cacert "$d/ca.crt" --cert "$d/admin.crt" --key "$d/admin.key" \
    "https://$K8S_API_IP:6443/readyz" >/dev/null && { echo "Kubernetes API ready"; exit 0; }
  sleep 10
done
echo "Kubernetes API not ready after 30 minutes" >&2
exit 1
EOH
    interpreter = ["/bin/bash", "-c"]
    environment = {
      K8S_API_IP = self.triggers.k8s_api_ip # gitleaks:allow (IP address, not a key)
      CA_PEM     = local.cluster_ca_certificate
      CERT_PEM   = local.client_certificate
      KEY_PEM    = local.client_key
    }
  }

  depends_on = [
    hcloud_server.controlplane,
    hcloud_server.worker,
    hcloud_firewall.firewall,
    hcloud_load_balancer_service.api,
    hcloud_load_balancer_target.controlplane
  ]
}
