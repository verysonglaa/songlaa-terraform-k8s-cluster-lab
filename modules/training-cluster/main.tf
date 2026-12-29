provider "kubernetes" {

  alias                  = "local"
  host                   = local.kubernetes_api
  client_certificate     = local.client_certificate
  client_key             = local.client_key
  cluster_ca_certificate = local.cluster_ca_certificate

}

provider "helm" {
  kubernetes = {
    host                   = local.kubernetes_api
    client_certificate     = local.client_certificate
    client_key             = local.client_key
    cluster_ca_certificate = local.cluster_ca_certificate
  }
}



locals {
  vms-enabled            = var.user-vms-enabled ? 1 : 0
  vms-unattached-enabled = var.user-vms-unattached-enabled ? 1 : 0
  hasWorker              = var.worker_count > 0 ? 1 : 0
  # label and taint of the AI node, the shared LLM and the trainees' models of the AI lab select it
  ai_node_key = "songlaa.com/ai"
}

resource "random_password" "rke2_cluster_secret" {
  length  = 256
  special = false
}

# Create Passwords for the students (shared by multiple apps like webshell, argocd)
resource "random_password" "student-passwords" {
  length           = 16
  special          = true
  override_special = ".-_"

  count = var.count-students
}

# Only the needed attributes: passing the whole resources triggers the deprecation warning of "number"
locals {
  student_passwords = [for p in random_password.student-passwords : { result = p.result, bcrypt_hash = p.bcrypt_hash }]
}

module "student-vms" {
  source = "./modules/student-vms"

  cluster_name = var.cluster_name

  count-students     = var.count-students
  student-passwords  = local.student_passwords
  studentname-prefix = var.studentname-prefix

  location  = var.location
  node_type = var.user_vm_node_type

  count = local.vms-enabled

}

module "student-vms-unattached" {
  source = "./modules/student-vms"

  cluster_name = var.cluster_name

  count-students     = var.user-vms-unattached-count
  student-passwords  = local.student_passwords
  studentname-prefix = var.studentname-prefix

  count     = local.vms-unattached-enabled
  location  = var.location
  node_type = var.user_vm_node_type

}
