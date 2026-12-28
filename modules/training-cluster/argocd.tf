
resource "kubernetes_namespace_v1" "argocd" {

  provider = kubernetes.local

  # Argo CD also manages this namespace (tracking annotation, labels); don't fight over metadata.
  lifecycle {
    ignore_changes = [metadata[0].labels, metadata[0].annotations]
  }

  depends_on = [
    null_resource.wait_for_k8s_api
  ]

  metadata {
    name = "argocd"

    labels = {
      certificate-wildcard          = "true"
      "kubernetes.io/metadata.name" = "argocd"
    }
  }
}

resource "random_password" "argocd-admin-password" {
  length           = 16
  special          = true
  override_special = "_%@"
}

resource "helm_release" "argocd" {

  name        = "argocd"
  repository  = "https://argoproj.github.io/argo-helm"
  chart       = "argo-cd"
  namespace   = kubernetes_namespace_v1.argocd.metadata.0.name
  version     = "10.20.13"
  wait        = true
  max_history = 2

  set = [
    {
      name  = "global.domain"
      value = "argocd.${var.cluster_name}.${var.cluster_domain}"
    },

    {
      name  = "configs.secret.argocdServerAdminPassword"
      value = random_password.argocd-admin-password.bcrypt_hash
    },

    {
      name  = "server.ingress.hostname"
      value = "argocd.${var.cluster_name}.${var.cluster_domain}"
    },

    {
      name  = "server.ingress.extraTls[0].hosts[0]"
      value = "argocd.${var.cluster_name}.${var.cluster_domain}"
    },

    {
      name  = "server.ingressGrpc.hostname"
      value = "argocd-grpc.${var.cluster_name}.${var.cluster_domain}"
    },

    {
      name  = "server.ingressGrpc.extraTls[0].hosts[0]"
      value = "argocd-grpc.${var.cluster_name}.${var.cluster_domain}"
    }
  ]
  # Only the local admin account. Trainees have no Argo CD access: the "default" project allows any
  # destination and cluster-scoped resources, so any Argo CD user who can create applications
  # there is effectively cluster-admin.
  values = [
    templatefile("${path.module}/manifests/argocd/values.yaml", { cluster_name = var.cluster_name, cluster_domain = var.cluster_domain }),
  ]
  timeout = 600 # it can take longer for the cluster to be ready

}





resource "helm_release" "argocd-applications" {
  name       = "argocd-applications"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  namespace  = kubernetes_namespace_v1.argocd.metadata.0.name
  version    = "2.0.10"

  # the restored wildcard secret must exist before cert-manager sees the Certificate
  depends_on = [kubernetes_secret_v1.wildcard_restore]

  values = [
    templatefile("${path.module}/manifests/argocd/applications/base/applications.yaml", {
      namespace = helm_release.argocd.namespace
    }),
  ]
}



# shared LLM for the AI labs (deploy/ai), only in trainings with AI
resource "helm_release" "argocd-ai" {
  count      = var.ai.enabled ? 1 : 0
  name       = "argocd-ai"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  namespace  = kubernetes_namespace_v1.argocd.metadata.0.name
  version    = "2.0.10"

  depends_on = [helm_release.argocd-applications]

  values = [file("${path.module}/manifests/argocd/applications/ai.yaml")]
}

resource "null_resource" "cleanup-before-destroy" {

  depends_on = [
    time_sleep.wait_for_argocd-cleanup,
  ]

  triggers = {
    kubeconfig = base64encode(local.kubeconfig_raw)

  }
  provisioner "local-exec" {
    when        = destroy
    command     = <<EOH
# Best effort: every call is time-boxed, so a broken cluster can never block terraform destroy.
KC=$(mktemp); trap 'rm -f "$KC"' EXIT
echo "$KUBECONFIG" | base64 --decode > "$KC"
kc() { timeout 120 kubectl --kubeconfig "$KC" --request-timeout=30s "$@" || echo "ignored failure: kubectl $*" >&2; }

kc patch applications.argoproj.io applications -n argocd --type merge -p '{"spec": {"syncPolicy": {"automated": null}}}'
kc -n argocd delete application haproxy-ingress --wait=false
kc -n argocd delete application applications --wait=false
kc delete ns ingress-haproxy --ignore-not-found=true --timeout=90s

# Wait for external-dns to remove the DNS records
sleep 60
kc -n argocd delete applicationsets --all --timeout=60s
kc -n argocd delete application --all --timeout=60s
# Whatever is left still carries the resources-finalizer. Once Helm removes the Argo CD controller
# nobody processes it and the argocd namespace never terminates, so drop it (the cluster goes away anyway).
for obj in $(kc -n argocd get applications.argoproj.io,applicationsets.argoproj.io -o name); do
  kc -n argocd patch "$obj" --type merge -p '{"metadata":{"finalizers":null}}'
done
# Kyverno webhooks block deletions once kyverno itself is gone
kc delete validatingwebhookconfigurations kyverno-resource-validating-webhook-cfg kyverno-policy-validating-webhook-cfg --ignore-not-found=true
EOH
    interpreter = ["/bin/bash", "-c"]
    environment = {
      KUBECONFIG = self.triggers.kubeconfig
    }
  }
}


resource "time_sleep" "wait_for_argocd-cleanup" {

  depends_on = [
    helm_release.argocd
  ]

  destroy_duration = "60s"
}

