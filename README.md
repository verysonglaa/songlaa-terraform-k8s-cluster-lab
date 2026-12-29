# songlaa training cluster (Terraform)

Creates the Kubernetes cluster for the songlaa container and Kubernetes trainings on [Hetzner Cloud](https://www.hetzner.com/cloud) with [RKE2](https://docs.rke2.io/), and a webshell for every trainee.

* **Terraform** (`modules/training-cluster`, run from `deliver/deploy`): servers for the controlplanes and workers, private network, load balancer for the Kubernetes API and RKE2, firewall, DNS records in Cloudflare, cluster CAs, and Argo CD with the ApplicationSets for the trainees.
* **Argo CD** (`deploy/`): platform components (ingress, certificates, storage, policies, dashboards) and the per-trainee environments (`charts/user-env`, webshell chart from [songlaa/webshell-env](https://github.com/songlaa/webshell-env)). Argo CD reads this repository, so it must stay public.
* **Runner** (`deliver/runner`): small VM in Hetzner that runs Terraform, reachable only on port 443 (works behind restrictive corporate networks).

## Trainings

`deliver/setup-training.sh` covers two variants:

| Variant | Trainings | Docker in the webshell |
|---|---|---|
| `standard` | Container training, Kubernetes training | dind (privileged) |
| `security` | Container security training, Kubernetes security training | rootless dind |

Rootless dind needs unprivileged user namespaces on the workers; the worker cloud-init allows them for rootless clusters (Ubuntu 24.04 restricts them by default).

Kyverno can block privileged containers per training: enable `priviledged-containers.yaml` (no privileged containers) or `priviledged-containers-exclude-rootless.yaml` (only rootless dind) in `deploy/kyverno-policies/kustomization.yaml`.

Sizing: plan about 3 GB RAM per trainee on the workers (cpx42: about 6 webshells). Check the availability of the server types in a location with the Hetzner API (`/v1/server_types`, `locations[].available`).

## Components

### Argo CD

Deploys the platform components and the trainee environments. There is only the local `admin` account (password in `current_instance/teacher.md`). Trainees have no Argo CD accounts: whoever can create applications in the `default` project can deploy cluster-scoped resources.

### external-dns and cert-manager

[external-dns](https://github.com/kubernetes-sigs/external-dns) creates the DNS records in Cloudflare. [cert-manager](https://cert-manager.io/) issues the wildcard certificate `*.training.cluster.songlaa.com` from Let's Encrypt with a Cloudflare DNS-01 challenge (`ClusterIssuer` `letsencrypt-prod-songlaa`). Kyverno copies the certificate only into explicitly labeled platform namespaces (`certificate-wildcard=true`); trainee namespaces do not receive the wildcard private key.

### Hetzner Cloud Controller Manager

The [Hetzner Cloud Controller Manager](https://github.com/hetznercloud/hcloud-cloud-controller-manager) creates load balancers for Services of type `LoadBalancer` and the routes between the nodes.

### Ingress: HAProxy

[haproxy-ingress](https://haproxy-ingress.github.io) is the only ingress controller and `haproxy` the default IngressClass. It also implements the [Gateway API](https://haproxy-ingress.github.io/docs/configuration/gateway-api/) (GatewayClass `haproxy`; Gateway and HTTPRoute, without filters and without status). Platform administrators manage Gateways and their TLS certificates; trainees use Ingress for the routing exercises.

### Storage: Longhorn

[Longhorn](https://longhorn.io/) provides volumes from the local disks of the nodes (default StorageClass `longhorn`, 2 replicas). Hetzner volumes are not used: a server can attach at most 16 volumes.

### Headlamp

[Headlamp](https://headlamp.dev) at https://kubedashboard.training.cluster.songlaa.com is the Kubernetes UI. Trainees log in with a token of their own service account (`kubectl create token userN-webshell`, troubleshooting lab) and see what their RBAC allows. For demos, `current_instance/teacher.md` contains a read-only token: built-in `view` ClusterRole without Secrets, plus read access to namespaces, nodes, PVs, storage and ingress classes.

### Image pulls

* Node images: the RKE2 [embedded registry mirror](https://docs.rke2.io/install/registry_mirror) (Spegel) shares images between the nodes over the private network, so the webshell image (~3 GB) and the lab images are pulled from the internet once per cluster. Docker Hub images go through `mirror.gcr.io` (`/etc/rancher/rke2/registries.yaml`). The `latest` tag is not shared, use pinned tags or digests.
* Trainee images: `docker pull` in the webshell runs in the dind daemon of the trainee, which has its own image store. It uses `mirror.gcr.io` as registry mirror, which avoids the Docker Hub rate limit (100 pulls per 6 hours and IP).

### Kyverno

[Kyverno](https://kyverno.io) (CEL-based `ValidatingPolicy`/`GeneratingPolicy`) enforces the trainee rules in `deploy/kyverno-policies` for namespaces with a `user` label:

* no extra capabilities except `NET_BIND_SERVICE`/`CAP_CHOWN`
* no tolerations for control plane nodes
* optional: no privileged containers (see [Trainings](#trainings))
* hostnames of Ingresses, HTTPRoutes and Gateway listeners must belong to the trainee (`<name>-userN.<domain>` or `userN.<domain>`), so nobody can take over the welcome page or the host of another trainee
* `sync-secrets.yaml` copies the wildcard certificate into labeled namespaces and the Cloudflare token into `external-dns`

## Security

* Nodes: the Hetzner firewall only opens the NodePorts (used in the trainings). There is no SSH; cluster traffic, including RKE2 joins, uses the private network.
* Pods outside `kube-system` cannot reach the Hetzner metadata service (`deny-cloud-metadata` CiliumClusterwideNetworkPolicy). The user_data of the controlplanes contains the Hetzner token and the cluster CA keys; workers only get the RKE2 token.
* Trainee webshells have no cluster-admin permissions (`cluster_admin = []` in `deliver/deploy/main.tf`, also for the teacher account `user1`); teachers use the admin kubeconfig. Each trainee service account may `get`, `list` and `watch` namespace metadata cluster-wide and `get`/`list` IngressClasses (discovery metadata only); this does not grant access to resources in other trainees' namespaces. Headlamp must still filter Pod lists to the trainee's namespace; Gateways remain namespace-scoped.
* Trainees cannot reach each other: the CiliumNetworkPolicy `trainee-isolation` in every trainee namespace denies ingress from the namespaces of other trainees. It denies only, so the NetworkPolicies of the labs behave like on any other cluster. Argo CD recreates it if a trainee deletes it.
* RKE2 installs no ingress controller of its own (`ingress-controller: none`).
* The Kubernetes API (load balancer, ports 443 and 6443) is public but requires the client certificate generated by Terraform.
* Privileged dind (`standard`) lets a trainee escape to the node. Use the `security` variant (rootless dind) and the matching Kyverno policy when this matters.
* The viking progress app may run `docker` commands in the webshells (`pods/exec`) only through a RoleBinding in each trainee namespace.

## Training environment

Every trainee (`userN`) gets:

* namespaces `userN`, `userN-quota` (ResourceQuota lab), `userN-monitoring` and `userN-psa` (Pod Security `restricted`)
* a [webshell](https://github.com/songlaa/webshell-env): VS Code in the browser (code-server) with Docker (dind sidecar), kubectl and the other lab tools. Ports of the trainee's containers are reachable at `https://userN.training.cluster.songlaa.com/proxy/<port>/`.

The environments are deployed by Argo CD ApplicationSets, which Terraform creates.

### Welcome page

The welcome page ([songlaa/welcome-training-app](https://github.com/songlaa/welcome-training-app)) at `https://welcome.training.cluster.songlaa.com/?token=<token>` lists every trainee account with webshell URL, password and links to the trainings and to the trainee's viking. Trainees enter their name to claim an account. The teacher view `/teacher?token=<teacher token>` also shows the admin accounts, the webshell status and a link to the viking overview. Both tokens are in `current_instance/teacher.md`. The training links come from the ConfigMap `welcome/welcome-config`, which `deploy.sh` writes.

### Vikings (lab progress)

[songlaa/viking-progress](https://github.com/songlaa/viking-progress) at `https://viking.training.cluster.songlaa.com` shows every trainee a viking boat (container training) and a house on an island (Kubernetes training) that grow with the finished labs. The teacher overview `/teacher` shows all trainees and how many finished each lab. The app checks the dind daemon (`docker ps`, `images`, `volumes`) and the trainee namespaces every minute; trainees can choose names and colors in the ConfigMap `viking` (ConfigMap lab).

### Shared LLM (AI labs)

Trainings set up with `AI=y` get [Ollama](https://ollama.com/) with `qwen2.5:3b` in the namespace `ai` (`deploy/ai`), on an own node with the label and taint `songlaa.com/ai=true` (cpx62, 16 vCPU / 32 GB). Only the trainee namespaces reach it (NetworkPolicy), there is no Ingress and no external API key. The webshells get `OLLAMA_HOST`, `OPENAI_BASE_URL` and `OPENAI_API_KEY` for k8sgpt, kubectl-ai and OpenAI compatible clients. In the AI lab (Kubernetes training, Ecosystem) the trainees also run an own small model on the AI node (toleration).

Hetzner bills stopped servers too, so the node is deleted while it is not needed and created again before the AI lab (about 3 minutes, the model is downloaded again; the rest of the cluster keeps running):

```bash
deliver/ai-node.sh off      # on|off|status, laptop
```

Measured on cpx62: one answer of the 3B model takes 1-2 s; 15 trainees asking at the same time for long answers (about 450 tokens) wait 20-70 s, the node generates about 90 tokens/s in total. Ollama answers 4 requests at the same time (`OLLAMA_NUM_PARALLEL`), more do not increase the throughput on CPUs.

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

The script asks for the number of trainees, the location (`sin` or `de`), the training (`standard`, the default: container and Kubernetes training; `security`: container security and Kubernetes security, Docker in the webshell runs rootless for the whole environment) optionally a file with the trainee e-mails (otherwise placeholder names) and whether the shared LLM for the AI labs is needed. It suggests the number of workers, then:

* creates or updates the runner and copies `lab.env` to it
* writes `prod.tfvars` and `emails.txt` on the runner and runs `deploy.sh` there (about 30 minutes)
* copies the account files to `deliver/deploy/current_instance/` and adds the kubectl context `songlaa-training`
* writes and prints `current_instance/summary.md`: accounts with passwords, websites, runner password, Argo CD admin password, Headlamp token and how to reach the teacher area of the training site (Cloudflare Access, trainer e-mail)

Answers can be preset as env vars (`TRAINEES`, `LOCATION`, `TRAINING`, `EMAILS`, `WORKERS`, `AI`, `USE_CONTEXT`). The next two sections describe the individual steps.

The script and its helpers open a new SSH connection to the runner for every step (and every 20 s while it waits for cloud-init), about 15-25 in total. If the key has a passphrase, the scripts load it into an ssh-agent once (`ssh-add -t 2h`, `deliver/lib/ssh-agent.sh`), so you enter the passphrase only once per run. The key is `RUNNER_KEY` or `~/.ssh/id_ed25519`. Without a running agent the script starts its own, which ends with the script. To enter the passphrase only once for several runs, load the key yourself:

```bash
eval "$(ssh-agent -s)"            # only if no agent is running
ssh-add -t 2h ~/.ssh/<your key>   # the key of the runner, see deliver/runner/README.md
```

The same applies to `teardown-training.sh`, `ai-node.sh`, `backup-certs.sh`, `fetch-accounts.sh`, `kubeconfig.sh` and `sync.sh`.

Before it starts, the script checks with the Hetzner API that the server types can be ordered in the location right now (`deliver/check-server-types.sh`, Hetzner Cloud cannot reserve capacity). If one is sold out, it stops and suggests alternatives: rerun with e.g. `WORKER_TYPE=cpx52` (also `CONTROLPLANE_TYPE`, `AI_NODE_TYPE`) or another location. Set up the cluster a few hours before the training, so there is time for a plan B.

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
  * `email-templates.txt`: one e-mail per trainee with webshell credentials, training links and the personal viking link
  * `accounts.csv`: all accounts (`user,role,name,email,password,webshell,container_training,kubernetes_training,viking`)
  * `teacher.md`: Argo CD admin password, read-only Headlamp token for demos, welcome page and viking teacher access, links to the teacher areas of the training sites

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

The upcoming trainings run without dedicated trainee VMs (`user-vms-enabled = false`, `user-vms-unattached-enabled = false`). The Terraform support is still there (`modules/training-cluster/modules/student-vms`, outputs `student-vm-ips` and `student-vm-ssh-keys`), but the scripts don't write SSH connection details for them. If a training needs them again, enable the variables in `prod.tfvars` and extend `create-user-info.sh` with the IP and private key per account (from the two outputs above).

## Troubleshooting

The admin kubeconfig is on the runner in `~/.kube/training-cluster-config` (`deploy.sh` writes it from `terraform output -raw training-kubeconfig`); on the laptop use `deliver/runner/kubeconfig.sh`.

The nodes have no SSH. For node-level debugging start a privileged pod on the node:

```bash
kubectl debug node/training-worker-0 -it --profile=sysadmin --image=mirror.gcr.io/alpine:3.25 -- chroot /host bash
export PATH=$PATH:/var/lib/rancher/rke2/bin
export CRI_CONFIG_FILE=/var/lib/rancher/rke2/agent/etc/crictl.yaml
crictl ps
journalctl -u rke2-agent   # rke2-server on the controlplanes
```

Delete the `node-debugger-*` pod afterwards.
