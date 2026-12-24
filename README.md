# Songlaa Kubernetes Training Cluster Setup with Terraform

## Overview

This setup provisions a Kubernetes Cluster to be used with our trainings.

We use [Hetzner](https://www.hetzner.com/cloud) as our cloud provider and [RKE2](https://docs.rke2.io/) to create the kubernetes cluster. [Kubernetes Cloud Controller Manager for Hetzner Cloud](https://github.com/hetznercloud/hcloud-cloud-controller-manager) to provision lobalancer from a Kubernetes service (type `Loadbalancer`) objects and also configure the networking & native routing for the Kubernetes cluster network traffic.

In order to deploy our songlaa Kubernetes Cluster the following steps are necessary:

1. Terraform to deploy base infrastructure
   * VM's for controlplane and worker nodes
   * Network
   * Loadbalancer for Kubernetes API and RKE2
   * Firewall
   * Hetzner Cloud Controller Manager for the Kubernetes Cluster Networking
2. Terraform to deploy and then bootstrap ArgoCD using our [training-setup](https://github.com/verysonglaa/training-setup)
3. ArgoCD to deploy resources student/user resources and other components like
   * Storage Provisioner (hcloud csi, longhorn)
   * Ingresscontroller
   * Cert-Manager
   * etc

## Docker and Kubernetes Training Changes
Repo Should be public because of argo.

### Todo

* Create Cloudflare and Hetzner tokens and put them into `~/.config/songlaa/lab.env` as `TF_VAR_*` (see [Usage](#usage))
* Cluster size: account for ~ 3GB per user in RAM on Host (3 User/8GB), check current Hetzner availability via the API (`/v1/server_types`, `locations[].available`). Default location is Singapore (`sin`).
* add students e-mails to scripts-4-student-communication/emails.txt


Plain Container:
* enable-dind
* apply kyverno policy "privileged containers"

Plain Kubernetes:
* disable-dind
* apply kyverno policy "privileged containers"


Kubernetes Intro:

* enable-dind
* enable docker-rootless
* apply kyverno policy "privileged containers - exluded images"

Kubernetes Security:

* enable-dind
* apply kyverno policy "privileged containers"

then run deliver/deploy/deploy.sh

### Components

#### argocd

ArgoCD is used to deploy components (e.g.) onto the cluster. ArgoCD is also used for the training itself.

There is a local `admin` account. The password can be extracted with `terraform output argocd-admin-password`

Each student/user also get a local account.

#### external-dns

We use external dns to add records to cloudflare.

#### cert-manager

[Cert Manager](https://cert-manager.io/) is used to issue Certificates (Let's Encrypt).
The [ACME Webhook for the hosttech DNS API](https://github.com/piccobit/cert-manager-webhook-hosttech) is used for `dns01` challenges with our DNS provider.

The following `ClusterIssuer` are available:

* `letsencrypt-prod-songlaa`: for dns01 challenge using cloudflare provider. The api-token is stored in cert-manager namespace

#### Hetzner Kubernetes Cloud Controller Manager

The [Kubernetes Cloud Controller Manager for Hetzner Cloud](https://github.com/hetznercloud/hcloud-cloud-controller-manager) is deployed and allows to provision LoadBalancer based on Services with type `LoadBalancer`.
The Cloud Controller Manager is also resposible to create all the necessary routes between the Kubernete Nodes. See [Network Support](https://github.com/hetznercloud/hcloud-cloud-controller-manager#networks-support) for details.

#### Hetzner CSI

To provision storage we use [Hetzner CSI Driver](https://github.com/hetznercloud/csi-driver).

The StorageClass `hcloud-volumes` is available. Be aware, `hcloud-volumes` are provisioned at our cloud provider and do cost. Furthermore we have [limits](https://docs.hetzner.com/cloud/volumes/faq/#is-there-a-limit-on-the-number-of-attached-volumes) ou how much storage we can provision or more precise, attache to a VM.

#### Headlamp

[Headlamp](https://headlamp.dev) replaces the archived Kubernetes Dashboard at https://kubedashboard.training.cluster.songlaa.com. Trainees log in with the shared token `kubectl -n headlamp get secret read-only-user-token -o jsonpath='{.data.token}' | base64 -d`. It is bound to the built-in `view` ClusterRole (no Secrets) plus read access to namespaces, nodes, PVs, storage and ingress classes.

#### Ingresscontroller: haproxy

[haproxy](https://github.com/haproxytech/helm-charts/tree/main/kubernetes-ingress) is used as ingress controller. `haproxy` is the default IngressClass

#### Longhorn

As our Kubernetes Nodes have enough local disk available, we use [longhorn](https://longhorn.io/) as a additional storage solution. The `longhorn` storageclass is set as the default storage class.

#### Kyverno

[Kyverno](https://kyverno.io) (>= 1.20, CEL-based `ValidatingPolicy`/`GeneratingPolicy` only) enforces the trainee rules in `deploy/kyverno-policies`. Trainee namespaces are selected by their `user` label:

* no extra capabilities except `NET_BIND_SERVICE`/`CAP_CHOWN`
* no tolerations for control plane nodes (including key-less `Exists` tolerations)
* optional per training: `priviledged-containers.yaml` or `priviledged-containers-exclude-rootless.yaml`
* `sync-secrets.yaml` clones the wildcard certificate into namespaces labeled `certificate-wildcard=true`, and the Cloudflare token into `external-dns`. This replaces config-syncer.

### Security

* Nodes: the Hetzner firewall only opens NodePorts (needed for the trainings). There is no SSH; cluster traffic (incl. RKE2 joins) uses the private network.
* Pods outside `kube-system` cannot reach the Hetzner metadata service (`deny-cloud-metadata` CiliumClusterwideNetworkPolicy, installed by RKE2 at bootstrap). The node user_data contains the RKE2 token, and on controlplanes also the Hetzner token and the cluster CA keys. Workers no longer carry the Hetzner token.
* Trainees are isolated from each other: their namespaces only accept traffic from the same trainee's namespaces and from the ingress controller (`charts/user-env/templates/networkpolicies.yaml`).
* Argo CD ships its upstream NetworkPolicies (chart >= 10).
* The Kubernetes API (LB, ports 443/6443) is public but requires the Terraform-generated client certificate.
* Privileged dind (non-rootless trainings) lets a trainee escape to the node. Use rootless dind plus the matching Kyverno policy when this matters.

## Training Environment

The training environment contains the following per student/user:

* Credentials
* All necessary namespaces
* RBAC to access the namespaces
* a [Webshell](https://github.com/verysonglaa/webshell-env) per student/user.

It is deployed with ArgoCD using ApplicationSets. The ApplicationSets are deployed with Terraform

### Access to the training environment

There is a Welcome page deployed at https://welcome.${cluster_name}.{cluster_domain} which contains a list for each student/user with the URL for the Webshell and also credentials.

## Usage

Terraform does not need SSH access to the nodes. It generates the cluster CAs itself (`modules/training-cluster/pki.tf`), and RKE2 picks them up on first boot. Terraform then builds the admin kubeconfig from them. The Kubernetes API is reachable on `https://api.training.cluster.songlaa.com:443` (and `:6443`).

When the local network blocks SSH or inspects TLS, run Terraform on the [runner VM](deliver/runner/README.md).

```bash
# ~/.config/songlaa/lab.env (chmod 600, never commit):
#   export TF_VAR_hcloud_api_token=...
#   export TF_VAR_cloudflare_api_token=...
#   export TF_VAR_cloudflare_zone_id=...
set -a; . ~/.config/songlaa/lab.env; set +a
cd deliver/deploy
cp prod.tfvars.example prod.tfvars   # adjust student count, workers, training type
./deploy.sh
```

## Troubleshooting

The kubeconfig is written to `~/.kube/training-cluster-config` by `deploy.sh` (`terraform output -raw training-kubeconfig`).

For node-level debugging, SSH to a node from inside Hetzner, e.g. from the runner. Use the Terraform-generated key from the state:

```bash
terraform state pull | jq -r '.resources[] | select(.type=="tls_private_key" and .name=="terraform") | .instances[0].attributes.private_key_openssh' > ~/.ssh/lab_node && chmod 600 ~/.ssh/lab_node
server1=$(terraform state pull | jq -r '.resources[] | select(.type == "hcloud_server" and .name == "controlplane") | .instances[0].attributes.ipv4_address')
ssh -i ~/.ssh/lab_node root@$server1
```

<https://docs.rke2.io/cluster_access>

```bash
export KUBECONFIG=/etc/rancher/rke2/rke2.yaml
export PATH=$PATH:/var/lib/rancher/rke2/bin
kubectl get pods --all-namespaces
helm ls --all-namespaces

export CRI_CONFIG_FILE=/var/lib/rancher/rke2/agent/etc/crictl.yaml
/var/lib/rancher/rke2/bin/crictl ps
```
