output "kubeconfig_raw" {
  description = "Admin kubeconfig using https://api.<cluster>.<domain>:443"
  value       = local.kubeconfig_public_raw
  sensitive   = true
}

output "argocd-admin-username" {
  value = "admin"
}

output "argocd-admin-password" {
  value = random_password.argocd-admin-password.result
}

output "argocd-url" {
  value = "https://argocd.${var.cluster_name}.${var.cluster_domain}"
}

output "student-passwords" {
  value     = [for p in local.student_passwords : { result = p.result }]
  sensitive = true
}

output "count-students" {
  value = var.count-students
}

output "studentname-prefix" {
  value = var.studentname-prefix
}

output "student-vm-ips" {
  value = var.user-vms-enabled ? module.student-vms[0].ip-address : []
}

output "student-vms-ssh_key" {
  value     = var.user-vms-enabled ? module.student-vms[0].user-ssh-keys : []
  sensitive = true
}