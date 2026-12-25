output "egress_ips" {
  description = "The fixed external IPs of the NAT VMs. All runner traffic of the region to the internet leaves from these IPs."
  value       = [for k in sort(keys(google_compute_address.egress)) : google_compute_address.egress[k].address]
}

output "internal_ips" {
  description = "The fixed internal IPs of the NAT VMs (the next hops of the ecmp routes)."
  value       = [for k in sort(keys(google_compute_address.internal)) : google_compute_address.internal[k].address]
}

output "ilb_ip" {
  description = "next_hop = ilb: the address of the load balancer next hop. Null for ecmp."
  value       = var.next_hop == "ilb" ? google_compute_address.ilb[0].address : null
}

output "instance_groups" {
  description = "The zonal managed instance groups, one NAT VM each."
  value       = [for k in sort(keys(local.groups)) : local.groups[k].name]
}

output "routes" {
  description = "The default routes through the NAT VMs."
  value       = var.next_hop == "ilb" ? [google_compute_route.ilb[0].name] : [for k in sort(keys(google_compute_route.ecmp)) : google_compute_route.ecmp[k].name]
}

output "google_api_routes" {
  description = "The routes to private.googleapis.com and restricted.googleapis.com through the default internet gateway."
  value       = [for k in sort(keys(google_compute_route.google_apis)) : google_compute_route.google_apis[k].name]
}

output "network_tag" {
  description = "The network tag of the NAT VMs."
  value       = local.tag
}
