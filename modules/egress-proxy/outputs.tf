output "proxy_url" {
  description = "The proxy URL for the runners (the internal load balancer address)."
  value       = "http://${google_compute_address.ilb.address}:${var.listen_port}"
}

output "egress_ips" {
  description = "The fixed external IPs of the proxy VMs. All proxied traffic leaves from these IPs."
  value       = [for k in sort(keys(google_compute_address.egress)) : google_compute_address.egress[k].address]
}

output "internal_ip" {
  description = "The internal load balancer address."
  value       = google_compute_address.ilb.address
}

output "backend_service" {
  description = "The regional backend service of the internal load balancer."
  value       = google_compute_region_backend_service.proxy.name
}

output "instance_groups" {
  description = "The two zonal managed instance groups, one proxy VM each."
  value       = [google_compute_instance_group_manager.proxy0.name, google_compute_instance_group_manager.proxy1.name]
}

output "service_account" {
  description = "The identity of the proxy VMs (logs and metrics only)."
  value       = google_service_account.proxy.email
}
