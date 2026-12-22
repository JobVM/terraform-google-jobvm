# --- Self-managed NAT VMs (egress = "self_nat") ----------------------------
# For fixed egress IPs at L3 (all TCP, UDP and ICMP), without Cloud NAT and
# its start delay (a measured delay of the first connection). Each region with runner
# VMs (the home region and each overflow region) gets its own NAT VMs
# (modules/self-nat): one standard VM per zone, each with a static external
# IP, and a static route 0.0.0.0/0 to them for the runner VMs of that
# region. The routes of a region apply only to the runner VMs with the
# region tag NAME-egress-REGION. The runner templates have the tag, and the
# controller adds it (JOBVM_REGION_TAGS) to each VM. See https://jobvm.dev/docs/egress.
#
# private_egress = "self_nat" with egress = "external_ip" creates the same
# NAT VMs, but only the VMs of private=true jobs get the region tag
# (JOBVM_PRIVATE_REGION_TAGS) and no external IP. The templates keep the
# external IP and get no region tag.

variable "self_nat_next_hop" {
  description = "Self-managed NAT (egress = self_nat): how the runner VMs reach the NAT VMs. \"ilb\": an internal passthrough Network Load Balancer is the next hop, and a failed NAT VM leaves in about 6 s. \"ecmp\": one route for each NAT VM, with no load balancer cost. But with ecmp, a running NAT VM that does not forward keeps its share of new connections. It keeps this share until autohealing recreates it."
  type        = string
  default     = "ilb"
  validation {
    condition     = contains(["ilb", "ecmp"], var.self_nat_next_hop)
    error_message = "self_nat_next_hop must be ilb or ecmp."
  }
}

variable "self_nat_machine_type" {
  description = "Self-managed NAT (egress = self_nat): the machine type of the NAT VMs (standard VMs, never spot). e2-medium sends up to 2 Gbps per VM."
  type        = string
  default     = "e2-medium"
}

variable "self_nat_zones" {
  description = "Self-managed NAT (egress = self_nat): the zones of the NAT VMs in the home region, one VM in each. Empty means the first two runner zones. Overflow regions use their first two zones."
  type        = list(string)
  default     = []
}

variable "self_nat_image" {
  description = "Self-managed NAT (egress = self_nat): the boot image of the NAT VMs (Debian 12; the startup script installs nftables and unattended-upgrades)."
  type        = string
  default     = "projects/debian-cloud/global/images/family/debian-12"
}

variable "self_nat_private_google_dns" {
  description = "Self-managed NAT (egress = self_nat): make the Cloud DNS private zones googleapis.com, pkg.dev and gcr.io, which resolve to private.googleapis.com. Then Google API traffic does not go through the NAT VMs, for example to the cache bucket and Artifact Registry. The zones apply to all VMs of the network. Null means true for a network that the module creates and false for an existing network."
  type        = bool
  default     = null
}

locals {
  self_nat = local.egress == "self_nat"
  # private_egress = self_nat: the same NAT VMs and routes, but only the
  # VMs of private=true jobs get the region tag (JOBVM_PRIVATE_REGION_TAGS).
  # The other VMs keep their external IP and have no route tag.
  private_self_nat = local.egress == "external_ip" && var.private_egress == "self_nat"
  # NAT VMs exist: for all runner VMs, or for private jobs only.
  nat_vms = local.self_nat || local.private_self_nat
  # The regions with runner VMs: the home region and the overflow regions.
  self_nat_regions = local.nat_vms ? merge(
    {
      (var.region) = {
        subnetwork = local.subnetwork
        cidr       = local.runner_cidr
        zones      = length(var.self_nat_zones) > 0 ? var.self_nat_zones : slice(local.zones, 0, min(2, length(local.zones)))
      }
    },
    {
      for r in var.overflow_regions : r => {
        subnetwork = local.overflow_subnets[r]
        cidr       = local.overflow_cidrs[r]
        zones      = slice(local.overflow_zones[r], 0, min(2, length(local.overflow_zones[r])))
      }
    },
  ) : {}
  # The tag of the runner VMs of each region (route_tags of the module).
  region_tags = { for r in concat([var.region], var.overflow_regions) : r => "${var.name}-egress-${r}" }
  # Extra tags of the runner VMs in each region (the templates and
  # JOBVM_REGION_TAGS). Empty lists for the other egress modes.
  egress_tags = { for r, t in local.region_tags : r => local.self_nat ? [t] : [] }
  # The tags of private=true jobs in each region (JOBVM_PRIVATE_REGION_TAGS).
  private_tags        = { for r, t in local.region_tags : r => [t] }
  self_nat_google_dns = coalesce(var.self_nat_private_google_dns, local.create_network)
  network_project     = local.create_network ? var.project_id : data.google_compute_subnetwork.existing[0].project
}

resource "google_project_service" "dns" {
  count              = local.nat_vms && local.self_nat_google_dns ? 1 : 0
  project            = local.network_project
  service            = "dns.googleapis.com"
  disable_on_destroy = false
}

module "self_nat" {
  source          = "./modules/self-nat"
  for_each        = local.self_nat_regions
  project_id      = var.project_id
  network_project = local.network_project
  region          = each.key
  zones           = each.value.zones
  name            = "${var.name}-nat-${each.key}"
  network         = local.network
  subnetwork      = each.value.subnetwork
  client_ranges   = [each.value.cidr]
  route_tags      = [local.region_tags[each.key]]
  next_hop        = var.self_nat_next_hop
  machine_type    = var.self_nat_machine_type
  image           = var.self_nat_image
  kms_key         = var.kms_key
  # The DNS zones are for the whole network: the home region makes them.
  private_google_dns = local.self_nat_google_dns && each.key == var.region
  enable_iap_ssh     = var.enable_iap_ssh
  labels             = { jobvm-install = lower(var.name) }
  # eBPF gateway metrics (gateway_ebpf.tf, https://jobvm.dev/docs/ebpf "Gateways").
  ebpf = local.gateway_ebpf_nat ? merge(local.gateway_ebpf, {
    service_account = google_service_account.gateway[0].email
    telemetry       = local.gateway_nat_telemetry
    otlp_endpoint   = var.vm_otlp_endpoint == null ? "" : var.vm_otlp_endpoint
  }) : null
  depends_on = [google_project_service.apis, google_project_service.dns]
}

output "self_nat" {
  description = "Self-managed NAT (egress = self_nat, or private_egress = self_nat): for each region, the fixed egress IPs, the NAT VM groups and the routes. Null for the other modes."
  value = local.nat_vms ? {
    for r, m in module.self_nat : r => {
      egress_ips        = m.egress_ips
      instance_groups   = m.instance_groups
      routes            = m.routes
      google_api_routes = m.google_api_routes
      route_tag         = local.region_tags[r]
    }
  } : null
}
