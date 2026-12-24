output "ipv4" {
  value = hcloud_server.runner.ipv4_address
}

output "code_server_url" {
  value = "https://${var.hostname}"
}

output "code_server_password" {
  value     = random_password.code_server.result
  sensitive = true
}

output "ssh_config" {
  value = <<-EOT
    Host songlaa-runner
      HostName ${var.hostname}
      User runner
      ProxyCommand openssl s_client -quiet -verify_return_error -alpn ssh -servername %h -connect %h:443
      ServerAliveInterval 30
  EOT
}
