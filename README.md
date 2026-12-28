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
   * Storage provisioner (Longhorn)
   * Ingresscontroller
   * Cert-Manager
   * etc

## Docker and Kubernetes Training Changes
Repo Should be public because of argo.

### Todo

* Create Cloudflare and Hetzner tokens and put them into `~/.config/songlaa/lab.env` as `TF_VAR_*` (see [Usage](#usage))
* Cluster size: account for ~ 3GB per user in RAM on Host (3 User/8GB), check current Hetzner availability via the API (`/v1/server_types`, `locations[].available`). Default location is Singapore (`sin`).
* Put the trainee e-mails into `deliver/deploy/scripts-4-student-communication/emails.txt` (see [Usage](#usage))


Plain Container:
* enable-dind
* apply kyverno policy "privileged containers"

Plain Kubernetes:
* disable-dind
* apply kyverno policy "privileged containers"


Kubernetes Intro:

* enable-dind
* enable docker-rootless
* apply kyverno policy "privileged containers - excluded images"

Kubernetes Security:

* enable-dind
* apply kyverno policy "privileged containers"

The Kyverno policies are enabled in `deploy/kyverno-policies/kustomization.yaml`. Then run `deliver/deploy/deploy.sh` (see [Usage](#usage)).

### Components

#### argocd

ArgoCD is used to deploy components (e.g.) onto the cluster. ArgoCD is also used for the training itself.

There is only the local `admin` account (password: `terraform output -raw argocd-admin-password`, also in `current_instance/teacher.md`). Trainees have no Argo CD accounts: anyone who can create applications in the `default` project can deploy cluster-scoped resources and is effectively cluster-admin.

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

#### Headlamp

[Headlamp](https://headlamp.dev) replaces the archived Kubernetes Dashboard at https://kubedashboard.training.cluster.songlaa.com. Trainees log in with the shared token `kubectl -n headlamp get secret read-only-user-token -o jsonpath='{.data.token}' | base64 -d`. It is bound to the built-in `view` ClusterRole (no Secrets) plus read access to namespaces, nodes, PVs, storage and ingress classes.

#### Ingresscontroller: haproxy

[haproxy](https://github.com/haproxytech/helm-charts/tree/main/kubernetes-ingress) is used as ingress controller. `haproxy` is the default IngressClass

#### Longhorn

[Longhorn](https://longhorn.io/) provides storage from the local disks of the nodes. `longhorn` is the only default StorageClass (2 replicas per volume). Hetzner Volumes (hcloud CSI) are not used: a server can attach at most 16 volumes, which is too few for several trainees per worker.

#### Image pulls

* Node images: the RKE2 [embedded registry mirror](https://docs.rke2.io/install/registry_mirror) (Spegel) shares images between the nodes over the private network, so the webshell image (~3 GB) and the lab images are pulled from the internet only once per cluster. Docker Hub images go through `mirror.gcr.io` (`/etc/rancher/rke2/registries.yaml`). The `latest` tag is not shared, use pinned tags or digests.
* Trainee images: `docker pull` in the webshell runs in the dind daemon of the trainee, which has its own image store. The webshell chart starts it with `--registry-mirror=https://mirror.gcr.io`, which avoids the Docker Hub rate limit (100 pulls per 6 hours and IP).

#### Kyverno

[Kyverno](https://kyverno.io) (>= 1.20, CEL-based `ValidatingPolicy`/`GeneratingPolicy` only) enforces the trainee rules in `deploy/kyverno-policies`. Trainee namespaces are selected by their `user` label:

* no extra capabilities except `NET_BIND_SERVICE`/`CAP_CHOWN`
* no tolerations for control plane nodes (including key-less `Exists` tolerations)
* optional per training: `priviledged-containers.yaml` or `priviledged-containers-exclude-rootless.yaml`
* `sync-secrets.yaml` clones the wildcard certificate into namespaces labeled `certificate-wildcard=true`, and the Cloudflare token into `external-dns`. This replaces config-syncer.

### Security

* Nodes: the Hetzner firewall only opens NodePorts (needed for the trainings). There is no SSH; cluster traffic (incl. RKE2 joins) uses the private network.
* Pods outside `kube-system` cannot reach the Hetzner metadata service (`deny-cloud-metadata` CiliumClusterwideNetworkPolicy, installed by RKE2 at bootstrap). The node user_data contains the RKE2 token, and on controlplanes also the Hetzner token and the cluster CA keys. Workers no longer carry the Hetzner token.
* Trainee webshells have no cluster-wide permissions (`cluster_admin = []` in `deliver/deploy/main.tf`, also for the teacher account `user1`); teachers use the admin kubeconfig. Trainees have no Argo CD accounts.
* RKE2 installs no ingress controller of its own (`ingress-controller: none`, RKE2 >= 1.36 would add Traefik as a second default IngressClass); HAProxy ingress is the only one.
* Trainees are isolated from each other: their namespaces only accept traffic from the same trainee's namespaces and from the ingress controller (`charts/user-env/templates/networkpolicies.yaml`).
* Argo CD ships its upstream NetworkPolicies (chart >= 10).
* The Kubernetes API (LB, ports 443/6443) is public but requires the Terraform-generated client certificate.
* Privileged dind (non-rootless trainings) lets a trainee escape to the node. Use rootless dind plus the matching Kyverno policy when this matters.

## Training Environment

The training environment contains the following per student/user:

* Credentials
* All necessary namespaces
* RBAC to access the namespaces
* a [webshell](https://github.com/songlaa/webshell-env) per student/user: VS Code in the browser (code-server) with docker (Docker-in-Docker sidecar), kubectl and other tools. Ports of the trainee's containers are reachable in the browser via `https://userN.<cluster>/proxy/<port>/`.

It is deployed with ArgoCD using ApplicationSets. The ApplicationSets are deployed with Terraform

### Access to the training environment

There is a welcome page ([songlaa/welcome-training-app](https://github.com/songlaa/welcome-training-app)) at `https://welcome.training.cluster.songlaa.com/?token=<token>`. It lists every trainee account with webshell URL, password and training links, trainees enter their name to claim an account. The teacher view `https://welcome.training.cluster.songlaa.com/teacher?token=<teacher token>` also shows admin accounts and the webshell status. Both tokens are in `current_instance/teacher.md`. The training links come from the ConfigMap `welcome/welcome-config`, which `deploy.sh` writes.

## Usage

Terraform does not need SSH access to the nodes. It generates the cluster CAs itself (`modules/training-cluster/pki.tf`), and RKE2 picks them up on first boot. Terraform then builds the admin kubeconfig from them. The Kubernetes API is reachable on `https://api.training.cluster.songlaa.com:443` (and `:6443`).

Terraform runs on the [runner VM](deliver/runner/README.md) (reachable on 443 only, works behind restrictive corporate networks). The Terraform state of the cluster lives there, in `~/lab/deliver/deploy`.

### One-time setup

1. Tokens in `~/.config/songlaa/lab.env` (`chmod 600`, never commit), on the laptop and on the runner:

   ```bash
   export TF_VAR_hcloud_api_token=...
   export TF_VAR_cloudflare_api_token=...
   export TF_VAR_cloudflare_zone_id=...
   export TF_VAR_allowed_source_ips='["<your egress IP>/32"]'   # who may reach the runner
   ```

2. Create the runner from the laptop (`deliver/runner`, see its README). It clones this repository to `~/lab`.

### Per training: everything in one go (laptop)

```bash
deliver/setup-training.sh
```

The script asks for the number of trainees, the location (`sin` or `de`), the training (`standard`, the default: container and Kubernetes training; `security`: container security and Kubernetes security, Docker in the webshell runs rootless for the whole environment) and optionally a file with the trainee e-mails (otherwise placeholder names). It suggests the number of workers, then:

* creates or updates the runner and copies `lab.env` to it
* writes `prod.tfvars` and `emails.txt` on the runner and runs `deploy.sh` there (about 30 minutes)
* copies the account files to `deliver/deploy/current_instance/` and adds the kubectl context `songlaa-training`
* writes and prints `current_instance/summary.md`: accounts with passwords, websites, runner password, Argo CD admin password, Headlamp token and how to reach the teacher area of the training site (Cloudflare Access, trainer e-mail)

Answers can be preset as env vars (`TRAINEES`, `LOCATION`, `TRAINING`, `EMAILS`, `WORKERS`, `USE_CONTEXT`). The next two sections describe the individual steps.

### Per training: on the runner

Open a terminal in the runner's code-server (`https://runner.training.cluster.songlaa.com`) or connect via SSH. All paths in this section are on the runner.

```bash
cd ~/lab && git pull
cd deliver/deploy
cp scripts-4-student-communication/emails.txt.example scripts-4-student-communication/emails.txt
vi scripts-4-student-communication/emails.txt   # one trainee e-mail per line (firstname.lastname@...)
cp prod.tfvars.example prod.tfvars               # first time only
vi prod.tfvars                                   # count-students, worker_count, dind settings
./deploy.sh
```

`deploy.sh`:

* checks the tokens and that `count-students` covers 1 teacher account (`user1`) + all trainees + 1 spare account (adjust with `TEACHER_ACCOUNTS` / `SPARE_ACCOUNTS`)
* runs `terraform apply` and writes the kubeconfig to `~/.kube/training-cluster-config`
* waits until all Argo CD applications are healthy, the wildcard certificate is issued and all webshells run
* writes `~/lab/deliver/deploy/current_instance/` (only readable by you, not in git):
  * `email-templates.txt`: one e-mail per trainee with webshell credentials, training links and the Headlamp token
  * `accounts.csv`: all accounts (`user,role,name,email,password,webshell,container_training,kubernetes_training`)
  * `teacher.md`: Argo CD admin password, Headlamp token, welcome page access, links to the teacher areas of the training sites

Re-create the files any time (e.g. after editing `emails.txt`) with `./scripts-4-student-communication/create-user-info.sh`.

Passwords and kubectl on the runner:

```bash
cd ~/lab/deliver/deploy
column -s, -t current_instance/accounts.csv | less -S          # all accounts
grep '^user3,' current_instance/accounts.csv | cut -d, -f5     # password of user3
export KUBECONFIG=~/.kube/training-cluster-config
kubectl get nodes
```

In code-server you can also open the files in the explorer and download them (right-click, *Download*).

### Per training: on your laptop

The laptop reaches the runner only over the 443 tunnel (SSH key of the runner, see `deliver/runner/README.md`). Run the scripts from your local checkout of this repository:

```bash
deliver/runner/kubeconfig.sh --use     # adds/updates context "songlaa-training" in ~/.kube/config (backup: config.bak)
kubectl get nodes

deliver/runner/fetch-accounts.sh       # copies current_instance/ from the runner to deliver/deploy/current_instance/
column -s, -t deliver/deploy/current_instance/accounts.csv | less -S
grep '^user3,' deliver/deploy/current_instance/accounts.csv | cut -d, -f5
```

Your other kubectl contexts stay untouched. `deliver/deploy/current_instance/` is not tracked by git; run `fetch-accounts.sh` again after re-creating the files on the runner. Both scripts accept `RUNNER_KEY=<ssh key>` and `RUNNER_IP=<ip>` (if local DNS is stale).

### Let's Encrypt certificates

Let's Encrypt issues at most 5 certificates for the same names per week. To survive several rebuilds, the certificates are backed up and reused:

* `deploy.sh` saves the cluster wildcard certificate (`*.training.cluster.songlaa.com`) to `deliver/deploy/certs/wildcard.json` on the runner once it is issued, `destroy.sh` saves it again before destroying the cluster (`cert-backup.sh save`).
* For a new cluster, `deploy.sh` passes the backup to Terraform if it is valid for at least 14 more days. Terraform restores the secret before Argo CD deploys cert-manager; cert-manager keeps it and only renews it 30 days before expiry.
* `deliver/backup-certs.sh` (laptop) copies the wildcard backup and the certbot state of the runner to `~/.config/songlaa/certs/` (private keys, `chmod 700`, never commit). `setup-training.sh` and `teardown-training.sh` call it; a new runner reuses `runner-letsencrypt.tgz` through its cloud-init.

Check: `openssl s_client -connect welcome.training.cluster.songlaa.com:443 </dev/null 2>/dev/null | openssl x509 -noout -serial -enddate` shows the same serial after a rebuild.

### After the training (laptop)

```bash
deliver/teardown-training.sh   # backs up the certificates, destroys cluster and runner, removes context and account files
```

Or step by step:

```bash
deliver/backup-certs.sh                    # laptop
cd ~/lab/deliver/deploy && ./destroy.sh    # on the runner
deliver/backup-certs.sh                    # laptop, picks up the backup written by destroy.sh
```

`destroy.sh` runs `terraform destroy` (if the cluster API hangs, it drops the in-cluster resources from the state and retries) and deletes DNS records left behind by external-dns/cert-manager (`cleanup-dns.sh --dry-run` shows them). On the laptop, remove the context with `deliver/runner/kubeconfig.sh --remove` and delete `deliver/deploy/current_instance/`. Destroy the runner as well if no training is coming up (`deliver/runner`: `terraform destroy`).

### Addendum: dedicated trainee VMs (currently not used)

The upcoming trainings run without dedicated trainee VMs (`user-vms-enabled = false`, `user-vms-unattached-enabled = false`). The Terraform support is still there (`modules/training-cluster/modules/student-vms`, outputs `student-vm-ips` and `student-vm-ssh-keys`), but the scripts no longer write SSH connection details for them. If a training needs them again, enable the variables in `prod.tfvars` and extend `create-user-info.sh` with the IP and private key per account (from the two outputs above).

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
