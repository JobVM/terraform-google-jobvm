# Self-managed NAT VMs for one region (egress = self_nat, https://jobvm.dev/docs/egress).
#
# One NAT VM per zone (default 2 zones). Each NAT VM:
#   - is in its own zonal managed instance group of size 1, from an
#     instance template of that zone with can_ip_forward = true,
#   - has a reserved static external IP (the fixed egress IP) and a
#     reserved static internal IP, both in the template. The group
#     recreates a failed VM with the same two IPs.
#   - is a standard VM. Spot is not allowed: a preempted NAT VM stops the
#     egress of its share of the runners.
#
# The runner VMs reach the NAT VMs through a static route 0.0.0.0/0 with
# the runner tags of this region (route_tags):
#   next_hop = "ilb":  an internal passthrough Network Load Balancer (all
#                      ports; the next hop forwards TCP, UDP and ICMP) is the
#                      next hop. Its health check removes a failed NAT VM.
#   next_hop = "ecmp": one route per NAT VM (next hop: its static internal
#                      IP), same priority. Google Cloud spreads flows by a
#                      hash. It ignores a route while its VM is stopped or
#                      deleted, but not while a running VM does not forward.
#
# Google API traffic must not go through a NAT VM (Google: "don't route
# the traffic through a next-hop VM or through a next-hop internal
# passthrough Network Load Balancer"). Thus the module adds routes to
# private.googleapis.com and restricted.googleapis.com through the default
# internet gateway, and (private_google_dns) DNS zones that send
# googleapis.com, pkg.dev and gcr.io to private.googleapis.com.

terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.20, < 8.0"
    }
  }
}

locals {
  tag     = "${var.name}-vm"
  members = { for i, z in var.zones : tostring(i) => z }
  rest    = { for k, z in local.members : k => z if k != "0" }
  startup = templatefile("${path.module}/startup.sh.tftpl", {
    client_ranges      = join(", ", var.client_ranges)
    conntrack_max      = var.conntrack_max
    conntrack_hashsize = max(1024, floor(var.conntrack_max / 4))
    # The connection limit of one runner VM: a quarter of the table.
    client_conntrack_max = max(1024, floor(var.conntrack_max / 4))
    health_port          = var.health_port
    # eBPF gateway metrics (https://jobvm.dev/docs/ebpf, "Gateways").
    ebpf            = var.ebpf != null
    ebpf_url        = try(var.ebpf.url, "")
    ebpf_sha256     = try(var.ebpf.sha256, "")
    ebpf_flags      = var.ebpf == null ? "" : join(" ", compact(["-gateway-kind=nat", "-client-ranges=${join(",", var.client_ranges)}", "-nft-table=ip/jobvm_nat", "-top-destinations=${var.ebpf.top_destinations}", "-top-sources=${var.ebpf.top_sources}", var.ebpf.args]))
    otelcol_version = try(var.ebpf.otelcol_version, "")
  })
  otelcol_config = var.ebpf == null ? "" : templatefile("${path.module}/files/otelcol.yaml.tftpl", {
    project_id    = var.project_id
    telemetry     = var.ebpf.telemetry
    otlp_endpoint = var.ebpf.otlp_endpoint
  })
  google_api_ranges = {
    private    = "199.36.153.8/30"
    restricted = "199.36.153.4/30"
  }
  # The DNS zones of Private Google Access: each name and its subdomains
  # resolve to private.googleapis.com.
  google_dns_zones = var.private_google_dns ? {
    googleapis = "googleapis.com."
    pkg-dev    = "pkg.dev."
    gcr-io     = "gcr.io."
  } : {}
  private_vips = ["199.36.153.8", "199.36.153.9", "199.36.153.10", "199.36.153.11"]
}

# The fixed egress IPs: one per NAT VM.
resource "google_compute_address" "egress" {
  for_each     = local.members
  project      = var.project_id
  name         = "${var.name}-egress-${each.key}"
  region       = var.region
  address_type = "EXTERNAL"
  network_tier = "PREMIUM"
}

# A fixed internal IP per NAT VM: the next hop of the ecmp routes. It stays
# the same when the group recreates the VM.
resource "google_compute_address" "internal" {
  for_each     = local.members
  project      = var.project_id
  name         = "${var.name}-int-${each.key}"
  region       = var.region
  address_type = "INTERNAL"
  purpose      = "GCE_ENDPOINT"
  subnetwork   = var.subnetwork
}

resource "google_compute_region_instance_template" "nat" {
  for_each       = local.members
  project        = var.project_id
  region         = var.region
  name_prefix    = "${var.name}-${each.key}-"
  description    = "JobVM NAT VM in ${each.value} (egress = self_nat)."
  machine_type   = var.machine_type
  can_ip_forward = true

  disk {
    boot         = true
    auto_delete  = true
    source_image = var.image
    disk_size_gb = 10
    disk_type    = "pd-balanced"

    dynamic "disk_encryption_key" {
      for_each = var.kms_key != null ? [1] : []
      content {
        kms_key_self_link = var.kms_key
      }
    }
  }

  network_interface {
    subnetwork = var.subnetwork
    network_ip = google_compute_address.internal[each.key].address
    access_config {
      nat_ip       = google_compute_address.egress[each.key].address
      network_tier = "PREMIUM"
    }
  }

  tags   = [local.tag]
  labels = merge(var.labels, { jobvm = "nat" })
  metadata = {
    startup-script          = local.startup
    jobvm-otelcol-config    = local.otelcol_config
    enable-guest-attributes = "TRUE"
    enable-oslogin          = "TRUE"
    block-project-ssh-keys  = "TRUE"
  }

  # No service account without the eBPF metrics: the NAT VM then calls no
  # Google API. The guest attribute (jobvm/nat) needs none. With them, the
  # account may write metrics and read the plugin binary only.
  dynamic "service_account" {
    for_each = var.ebpf == null ? [] : [var.ebpf.service_account]
    content {
      email  = service_account.value
      scopes = ["https://www.googleapis.com/auth/cloud-platform"]
    }
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  # Standard VMs: a NAT VM must not be preempted.
  scheduling {
    automatic_restart   = true
    on_host_maintenance = "MIGRATE"
    preemptible         = false
    provisioning_model  = "STANDARD"
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Autohealing: recreate a VM when its forwarding setup is gone (/livez) for
# 60 s. A reboot takes about 35 s (measured); 30 s made the group recreate a
# VM that was only rebooting (measured). It does not check the uplink: an
# internet fault would recreate all NAT VMs at the same time.
resource "google_compute_health_check" "heal" {
  project             = var.project_id
  name                = "${var.name}-heal"
  check_interval_sec  = 10
  timeout_sec         = 5
  healthy_threshold   = 2
  unhealthy_threshold = 6
  http_health_check {
    port         = var.health_port
    request_path = "/livez"
  }
}

# Group 0 updates first. The other groups update after it is updated, so a
# template change never stops all NAT VMs at the same time.
resource "google_compute_instance_group_manager" "first" {
  project            = var.project_id
  name               = "${var.name}-0"
  zone               = local.members["0"]
  base_instance_name = "${var.name}-0"
  target_size        = 1
  version {
    instance_template = google_compute_region_instance_template.nat["0"].id
  }
  auto_healing_policies {
    health_check      = google_compute_health_check.heal.id
    initial_delay_sec = 120
  }
  # The static IPs can be on one VM only: recreate, never surge.
  update_policy {
    type                  = "PROACTIVE"
    minimal_action        = "REPLACE"
    replacement_method    = "RECREATE"
    max_surge_fixed       = 0
    max_unavailable_fixed = 1
  }
  wait_for_instances        = true
  wait_for_instances_status = "UPDATED"
  timeouts {
    create = "15m"
    update = "15m"
  }
}

resource "google_compute_instance_group_manager" "rest" {
  for_each           = local.rest
  project            = var.project_id
  name               = "${var.name}-${each.key}"
  zone               = each.value
  base_instance_name = "${var.name}-${each.key}"
  target_size        = 1
  version {
    instance_template = google_compute_region_instance_template.nat[each.key].id
  }
  auto_healing_policies {
    health_check      = google_compute_health_check.heal.id
    initial_delay_sec = 120
  }
  update_policy {
    type                  = "PROACTIVE"
    minimal_action        = "REPLACE"
    replacement_method    = "RECREATE"
    max_surge_fixed       = 0
    max_unavailable_fixed = 1
  }
  wait_for_instances        = true
  wait_for_instances_status = "UPDATED"
  timeouts {
    create = "15m"
    update = "15m"
  }
  depends_on = [google_compute_instance_group_manager.first]
}

locals {
  groups = merge(
    { "0" = google_compute_instance_group_manager.first },
    google_compute_instance_group_manager.rest,
  )
}

# --- Next hop: internal passthrough Network Load Balancer ------------------

# A fast check, so that a NAT VM that does not forward leaves the pool after
# 2 failed probes (about 6 s). /healthz also checks the uplink.
resource "google_compute_health_check" "lb" {
  count               = var.next_hop == "ilb" ? 1 : 0
  project             = var.project_id
  name                = "${var.name}-lb"
  check_interval_sec  = 3
  timeout_sec         = 3
  healthy_threshold   = 2
  unhealthy_threshold = 2
  http_health_check {
    port         = var.health_port
    request_path = "/healthz"
  }
}

resource "google_compute_region_backend_service" "nat" {
  count                 = var.next_hop == "ilb" ? 1 : 0
  project               = var.project_id
  name                  = var.name
  region                = var.region
  load_balancing_scheme = "INTERNAL"
  # A next hop load balancer forwards all protocols, whatever this protocol
  # is. L3_DEFAULT is not allowed for a next hop.
  protocol      = "TCP"
  health_checks = [google_compute_health_check.lb[0].id]
  # CLIENT_IP: the hash of the source and the destination IP. All
  # connections from one runner VM to one destination use the same NAT VM,
  # and thus the same egress IP. With the default (5-tuple), two connections
  # to the same host can leave from two egress IPs (measured).
  session_affinity                = "CLIENT_IP"
  connection_draining_timeout_sec = 0
  dynamic "backend" {
    for_each = local.groups
    content {
      group          = backend.value.instance_group
      balancing_mode = "CONNECTION"
    }
  }
}

resource "google_compute_address" "ilb" {
  count        = var.next_hop == "ilb" ? 1 : 0
  project      = var.project_id
  name         = "${var.name}-ilb"
  region       = var.region
  address_type = "INTERNAL"
  subnetwork   = var.subnetwork
}

resource "google_compute_forwarding_rule" "nat" {
  count                 = var.next_hop == "ilb" ? 1 : 0
  project               = var.project_id
  name                  = var.name
  region                = var.region
  load_balancing_scheme = "INTERNAL"
  ip_protocol           = "TCP"
  all_ports             = true
  ip_address            = google_compute_address.ilb[0].address
  backend_service       = google_compute_region_backend_service.nat[0].id
  network               = var.network
  subnetwork            = var.subnetwork
  allow_global_access   = var.global_access
}

resource "google_compute_route" "ilb" {
  count        = var.next_hop == "ilb" ? 1 : 0
  project      = var.network_project
  name         = "${var.name}-default"
  description  = "JobVM self_nat: runner egress of ${var.region} through the NAT VMs (load balancer next hop)."
  network      = var.network
  dest_range   = "0.0.0.0/0"
  priority     = var.route_priority
  tags         = var.route_tags
  next_hop_ilb = google_compute_forwarding_rule.nat[0].id
}

# --- Next hop: one route per NAT VM (ECMP) ----------------------------------

resource "google_compute_route" "ecmp" {
  for_each    = var.next_hop == "ecmp" ? local.members : {}
  project     = var.network_project
  name        = "${var.name}-default-${each.key}"
  description = "JobVM self_nat: runner egress of ${var.region} through NAT VM ${each.key} in ${each.value} (ECMP)."
  network     = var.network
  dest_range  = "0.0.0.0/0"
  priority    = var.route_priority
  tags        = var.route_tags
  next_hop_ip = google_compute_address.internal[each.key].address
  depends_on  = [google_compute_instance_group_manager.first, google_compute_instance_group_manager.rest]
}

# --- Google APIs: not through the NAT VMs -----------------------------------

resource "google_compute_route" "google_apis" {
  for_each         = local.google_api_ranges
  project          = var.network_project
  name             = "${var.name}-${each.key}-googleapis"
  description      = "JobVM self_nat: ${each.key}.googleapis.com through the default internet gateway (Private Google Access), not through the NAT VMs."
  network          = var.network
  dest_range       = each.value
  priority         = var.google_api_route_priority
  tags             = var.route_tags
  next_hop_gateway = "default-internet-gateway"
}

resource "google_dns_managed_zone" "google" {
  for_each    = local.google_dns_zones
  project     = var.network_project
  name        = "${var.name}-${each.key}"
  dns_name    = each.value
  description = "JobVM self_nat: ${trimsuffix(each.value, ".")} through Private Google Access (private.googleapis.com)."
  visibility  = "private"
  private_visibility_config {
    networks {
      network_url = var.network
    }
  }
}

resource "google_dns_record_set" "google_a" {
  for_each     = local.google_dns_zones
  project      = var.network_project
  managed_zone = google_dns_managed_zone.google[each.key].name
  name         = each.key == "googleapis" ? "private.googleapis.com." : each.value
  type         = "A"
  ttl          = 300
  rrdatas      = local.private_vips
}

resource "google_dns_record_set" "google_cname" {
  for_each     = local.google_dns_zones
  project      = var.network_project
  managed_zone = google_dns_managed_zone.google[each.key].name
  name         = "*.${each.value}"
  type         = "CNAME"
  ttl          = 300
  rrdatas      = [each.key == "googleapis" ? "private.googleapis.com." : each.value]
}

# --- Firewall ---------------------------------------------------------------
# The NAT VMs have external IPs. Only these rules open ingress to them: the
# runner ranges (all protocols: the forwarded traffic), the Google health
# checkers on the health port, and IAP SSH when enable_iap_ssh is true.
# The VPC denies all other ingress. There is no SSH from the internet.

resource "google_compute_firewall" "clients" {
  project       = var.network_project
  name          = "${var.name}-clients"
  network       = var.network
  direction     = "INGRESS"
  source_ranges = var.client_ranges
  target_tags   = [local.tag]
  allow {
    protocol = "all"
  }
}

resource "google_compute_firewall" "health" {
  project       = var.network_project
  name          = "${var.name}-health"
  network       = var.network
  direction     = "INGRESS"
  source_ranges = ["35.191.0.0/16", "130.211.0.0/22"]
  target_tags   = [local.tag]
  allow {
    protocol = "tcp"
    ports    = [tostring(var.health_port)]
  }
}

resource "google_compute_firewall" "iap_ssh" {
  count         = var.enable_iap_ssh ? 1 : 0
  project       = var.network_project
  name          = "${var.name}-iap-ssh"
  network       = var.network
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = [local.tag]
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}
