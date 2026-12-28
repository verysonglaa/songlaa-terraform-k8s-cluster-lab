resource "tls_private_key" "terraform" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P384"
}

resource "hcloud_ssh_key" "terraform" {
  name       = "terraform-${var.cluster_name}"
  public_key = tls_private_key.terraform.public_key_openssh
}

// Control Plane Node
resource "hcloud_placement_group" "controlplane" {
  name = "controlplane-${var.cluster_name}"
  type = "spread"
  labels = {
    cluster : var.cluster_name,
    controlplane : "true"
  }
}

resource "hcloud_server" "controlplane" {

  depends_on = [
    hcloud_load_balancer_service.rke2,
    hcloud_network_subnet.subnet
  ]

  count = var.controlplane_count

  lifecycle {
    ignore_changes = [
      # Ignore user_data for existing nodes as this requires a replacement
      user_data
    ]
  }

  name        = "${var.cluster_name}-controlplane-${count.index}"
  location    = var.location
  image       = var.node_image_type
  server_type = var.controlplane_type

  placement_group_id = hcloud_placement_group.controlplane.id

  # Attach the private network at creation time, so the NIC is configured on first boot
  # (a separately attached network is hot-plugged and stays DOWN on Ubuntu).
  network {
    network_id = hcloud_network.network.id
    alias_ips  = [] # without this the provider shows a perpetual diff and re-attaches the network (new IPs!)
  }

  labels = {
    cluster : var.cluster_name,
    controlplane : "true"
  }

  ssh_keys = [hcloud_ssh_key.terraform.name]


  user_data = templatefile("${path.module}/manifests/cloudinit-controlplane.yaml", {
    api_token = var.hcloud_api_token,

    clustername = var.cluster_name,

    rke2_version        = var.rke2_version,
    rke2_cluster_secret = random_password.rke2_cluster_secret.result

    extra_ssh_keys = var.extra_ssh_keys,

    lb_id          = hcloud_load_balancer.lb.id,
    lb_address     = hcloud_load_balancer_network.lb.ip,
    lb_external_v4 = hcloud_load_balancer.lb.ipv4,
    lb_external_v6 = hcloud_load_balancer.lb.ipv6,

    network = hcloud_network.network.id

    controlplane_index = count.index,

    k8s_api_hostnames = ["api.${var.cluster_name}.${var.cluster_domain}"]

    k8s-cluster-cidr = var.k8s-cluster-cidr
    networkzone      = var.networkzone
    location         = var.location

    first_install = var.first_install

    # Custom CAs only for the node that initialises the cluster; joining nodes get them from the datastore.
    tls_files = count.index == 0 && var.first_install ? local.rke2_tls_files : {}
  })
}



resource "null_resource" "cleanup-node-before-destroy" {

  count = var.worker_count

  triggers = {
    kubeconfig = base64encode(local.kubeconfig_raw)
    nodename   = "${var.cluster_name}-worker-${count.index}"

  }
  provisioner "local-exec" {
    when        = destroy
    command     = <<EOH
KC=$(mktemp); trap 'rm -f "$KC"' EXIT
echo "$KUBECONFIG" | base64 --decode > "$KC"
timeout 60 kubectl --kubeconfig "$KC" --request-timeout=20s cordon "$NODENAME" || true
timeout 60 kubectl --kubeconfig "$KC" --request-timeout=20s delete node "$NODENAME" --wait=false || true
EOH
    interpreter = ["/bin/bash", "-c"]
    environment = {
      KUBECONFIG = self.triggers.kubeconfig
      NODENAME   = self.triggers.nodename
    }
  }
}

// Worker Node
resource "hcloud_server" "worker" {
  count = var.worker_count

  depends_on = [
    hcloud_network_subnet.subnet
  ]

  lifecycle {
    ignore_changes = [
      # Ignore user_data for existing nodes as this requires a replacement
      user_data
    ]
  }


  name        = "${var.cluster_name}-worker-${count.index}"
  location    = var.location
  image       = var.node_image_type
  server_type = var.worker_type

  labels = {
    cluster : var.cluster_name,
    worker : "true"
  }

  # Attach the private network at creation time, so the NIC is configured on first boot
  # (a separately attached network is hot-plugged and stays DOWN on Ubuntu).
  network {
    network_id = hcloud_network.network.id
    alias_ips  = [] # without this the provider shows a perpetual diff and re-attaches the network (new IPs!)
  }

  ssh_keys = [hcloud_ssh_key.terraform.name]

  user_data = templatefile("${path.module}/manifests/cloudinit-worker.yaml", {
    rke2_version        = var.rke2_version,
    rke2_cluster_secret = random_password.rke2_cluster_secret.result,

    extra_ssh_keys = var.extra_ssh_keys,

    lb_address = hcloud_load_balancer_network.lb.ip,

    rootless_userns = var.webshell-settings.dind-rootless,

    node_labels = [],
    node_taints = [],
  })
}

// AI node: runs only the shared LLM (Ollama) and the trainees' own models of the AI lab
resource "hcloud_server" "ai" {
  count = var.ai.enabled && var.ai.node ? 1 : 0

  depends_on = [
    hcloud_network_subnet.subnet
  ]

  lifecycle {
    ignore_changes = [user_data]
  }

  name        = "${var.cluster_name}-ai-0"
  location    = var.location
  image       = var.node_image_type
  server_type = var.ai.node_type

  labels = {
    cluster : var.cluster_name,
    ai : "true"
  }

  network {
    network_id = hcloud_network.network.id
    alias_ips  = []
  }

  ssh_keys = [hcloud_ssh_key.terraform.name]

  user_data = templatefile("${path.module}/manifests/cloudinit-worker.yaml", {
    rke2_version        = var.rke2_version,
    rke2_cluster_secret = random_password.rke2_cluster_secret.result,

    extra_ssh_keys = var.extra_ssh_keys,

    lb_address = hcloud_load_balancer_network.lb.ip,

    rootless_userns = false,

    node_labels = ["${local.ai_node_key}=true"],
    node_taints = ["${local.ai_node_key}=true:NoSchedule"],
  })
}

resource "null_resource" "cleanup-ai-node-before-destroy" {
  count = length(hcloud_server.ai)

  triggers = {
    kubeconfig = base64encode(local.kubeconfig_raw)
    nodename   = hcloud_server.ai[count.index].name
  }
  provisioner "local-exec" {
    when        = destroy
    command     = <<EOH
KC=$(mktemp); trap 'rm -f "$KC"' EXIT
echo "$KUBECONFIG" | base64 --decode > "$KC"
timeout 60 kubectl --kubeconfig "$KC" --request-timeout=20s cordon "$NODENAME" || true
timeout 60 kubectl --kubeconfig "$KC" --request-timeout=20s delete node "$NODENAME" --wait=false || true
EOH
    interpreter = ["/bin/bash", "-c"]
    environment = {
      KUBECONFIG = self.triggers.kubeconfig
      NODENAME   = self.triggers.nodename
    }
  }
}

