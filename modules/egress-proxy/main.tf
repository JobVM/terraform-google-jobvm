# A managed egress proxy pair (https://jobvm.dev/docs/egress).
#
# Two Envoy VMs, one per zone, each with a static external IP. All proxied
# traffic leaves from these two IPs. An internal passthrough Network Load
# Balancer gives the runners one proxy address. Its health check removes a
# failed proxy from the pool in about 6 s. The Envoy config is a template
# in files/envoy.yaml.tftpl.
#
# Each proxy VM is in its own zonal managed instance group of size 1. The
# group recreates a VM that fails its autohealing check, with the same
# static IP (it is in the instance template of that zone). The second group
# updates only after the first group is updated (depends_on), so a template
# change never stops both proxies at the same time.

terraform {
  # The cross-variable validation of listen_port needs 1.9.
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.20, < 8.0"
    }
  }
}

locals {
  tag        = "${var.name}-proxy"
  members    = { for i, z in var.zones : tostring(i) => z }
  needs_gcp  = var.telemetry == "gcp" || var.access_log == "cloud_logging"
  needs_otlp = var.telemetry == "otlp" || var.access_log == "otlp"
  otelcol    = var.telemetry != "off" || var.access_log != "off"
  # A host name, or with allowed_domains: one of the domains or a subdomain.
  host_regex = length(var.allowed_domains) == 0 ? "[A-Za-z0-9._-]+" : "(([A-Za-z0-9-]+\\.)*(${join("|", [for d in var.allowed_domains : replace(d, ".", "\\.")])}))"
  envoy = templatefile("${path.module}/files/envoy.yaml.tftpl", {
    listen_port        = var.listen_port
    health_port        = var.health_port
    client_ranges      = var.client_ranges
    port_regex         = join("|", [for p in var.ports : tostring(p)])
    host_regex         = local.host_regex
    telemetry          = var.telemetry != "off"
    trace_percent      = var.trace_percent
    access_log         = var.access_log != "off"
    access_log_percent = var.access_log_percent
  })
  otelcol_config = templatefile("${path.module}/files/otelcol.yaml.tftpl", {
    project_id    = var.project_id
    telemetry     = var.telemetry
    access_log    = var.access_log
    otlp_endpoint = var.otlp_endpoint
    needs_gcp     = local.needs_gcp
    needs_otlp    = local.needs_otlp
  })
  startup = templatefile("${path.module}/startup.sh.tftpl", {
    envoy_version   = var.envoy_version
    envoy_sha256    = var.envoy_sha256
    listen_port     = var.listen_port
    health_port     = var.health_port
    otelcol         = local.otelcol
    otelcol_version = var.otelcol_version
    # eBPF gateway metrics (https://jobvm.dev/docs/ebpf, "Gateways").
    ebpf        = var.ebpf != null
    ebpf_url    = try(var.ebpf.url, "")
    ebpf_sha256 = try(var.ebpf.sha256, "")
    ebpf_flags  = var.ebpf == null ? "" : join(" ", compact(["-gateway-kind=proxy", "-proxy-ports=${var.listen_port}", "-client-ranges=${join(",", var.client_ranges)}", "-top-destinations=${var.ebpf.top_destinations}", "-top-sources=${var.ebpf.top_sources}", var.ebpf.args]))
  })
  proxy_roles = concat(
    var.telemetry == "gcp" ? ["roles/telemetry.tracesWriter", "roles/monitoring.metricWriter"] : [],
    var.access_log == "cloud_logging" ? ["roles/logging.logWriter"] : [],
  )
}

check "otlp_endpoint" {
  assert {
    condition     = !local.needs_otlp || can(regex("^https?://", var.otlp_endpoint))
    error_message = "telemetry or access_log \"otlp\" needs otlp_endpoint, for example http://10.0.0.5:4318."
  }
}

resource "google_project_service" "telemetry" {
  for_each           = local.needs_gcp ? toset(["telemetry.googleapis.com", "monitoring.googleapis.com", "cloudtrace.googleapis.com", "logging.googleapis.com"]) : toset([])
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_service_account" "proxy" {
  project      = var.project_id
  account_id   = "${var.name}-proxy"
  display_name = "JobVM egress proxy VMs"
}

resource "google_project_iam_member" "proxy" {
  for_each = toset(local.proxy_roles)
  project  = var.project_id
  role     = each.value
  member   = "serviceAccount:${google_service_account.proxy.email}"
}

# The fixed egress IPs: one per proxy VM.
resource "google_compute_address" "egress" {
  for_each     = local.members
  project      = var.project_id
  name         = "${var.name}-proxy-egress-${each.key}"
  region       = var.region
  address_type = "EXTERNAL"
  network_tier = "PREMIUM"
}

# The proxy address for the runners.
resource "google_compute_address" "ilb" {
  project      = var.project_id
  name         = "${var.name}-proxy-ilb"
  region       = var.region
  address_type = "INTERNAL"
  subnetwork   = var.subnetwork
}

resource "google_compute_region_instance_template" "proxy" {
  for_each     = local.members
  project      = var.project_id
  region       = var.region
  name_prefix  = "${var.name}-proxy-${each.key}-"
  description  = "JobVM egress proxy (Envoy ${var.envoy_version}) in ${each.value}."
  machine_type = var.machine_type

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
    access_config {
      nat_ip       = google_compute_address.egress[each.key].address
      network_tier = "PREMIUM"
    }
  }

  tags   = [local.tag]
  labels = { jobvm = "proxy" }
  metadata = {
    startup-script          = local.startup
    jobvm-envoy-config      = local.envoy
    jobvm-otelcol-config    = local.otelcol ? local.otelcol_config : ""
    enable-guest-attributes = "TRUE"
    enable-oslogin          = "TRUE"
    block-project-ssh-keys  = "TRUE"
  }

  service_account {
    email  = google_service_account.proxy.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  # Standard VMs: a proxy must not be preempted.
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

# Autohealing: recreate a VM when Envoy does not answer for 30 s. The
# initial delay covers the Envoy download at the first boot.
resource "google_compute_health_check" "heal" {
  project             = var.project_id
  name                = "${var.name}-proxy-heal"
  check_interval_sec  = 10
  timeout_sec         = 5
  healthy_threshold   = 2
  unhealthy_threshold = 3
  http_health_check {
    port         = var.health_port
    request_path = "/healthz"
  }
}

# Load balancer health: a fast check, so that a failed proxy leaves the pool
# after 2 failed probes (about 6 s).
resource "google_compute_health_check" "lb" {
  project             = var.project_id
  name                = "${var.name}-proxy-lb"
  check_interval_sec  = 3
  timeout_sec         = 3
  healthy_threshold   = 2
  unhealthy_threshold = 2
  http_health_check {
    port         = var.health_port
    request_path = "/healthz"
  }
}

resource "google_compute_instance_group_manager" "proxy0" {
  project            = var.project_id
  name               = "${var.name}-proxy-0"
  zone               = local.members["0"]
  base_instance_name = "${var.name}-proxy-0"
  target_size        = 1
  version {
    instance_template = google_compute_region_instance_template.proxy["0"].id
  }
  auto_healing_policies {
    health_check      = google_compute_health_check.heal.id
    initial_delay_sec = 180
  }
  # The static IP can be on one VM only: recreate, never surge.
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

resource "google_compute_instance_group_manager" "proxy1" {
  project            = var.project_id
  name               = "${var.name}-proxy-1"
  zone               = local.members["1"]
  base_instance_name = "${var.name}-proxy-1"
  target_size        = 1
  version {
    instance_template = google_compute_region_instance_template.proxy["1"].id
  }
  auto_healing_policies {
    health_check      = google_compute_health_check.heal.id
    initial_delay_sec = 180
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
  # Update one proxy at a time.
  depends_on = [google_compute_instance_group_manager.proxy0]
}

resource "google_compute_region_backend_service" "proxy" {
  project                         = var.project_id
  name                            = "${var.name}-proxy"
  region                          = var.region
  load_balancing_scheme           = "INTERNAL"
  protocol                        = "TCP"
  health_checks                   = [google_compute_health_check.lb.id]
  connection_draining_timeout_sec = 30
  backend {
    group          = google_compute_instance_group_manager.proxy0.instance_group
    balancing_mode = "CONNECTION"
  }
  backend {
    group          = google_compute_instance_group_manager.proxy1.instance_group
    balancing_mode = "CONNECTION"
  }
}

resource "google_compute_forwarding_rule" "proxy" {
  project               = var.project_id
  name                  = "${var.name}-proxy"
  region                = var.region
  load_balancing_scheme = "INTERNAL"
  ip_protocol           = "TCP"
  ports                 = [tostring(var.listen_port)]
  ip_address            = google_compute_address.ilb.address
  backend_service       = google_compute_region_backend_service.proxy.id
  network               = var.network
  subnetwork            = var.subnetwork
  # Runner VMs in overflow regions reach the proxy from other regions.
  allow_global_access = var.global_access
}

# --- Firewall ---------------------------------------------------------------
# The proxy VMs have external IPs. Only these rules open ingress to them:
# the runner subnet on the proxy port, the Google health checkers on the
# health port, and
# IAP SSH when enable_iap_ssh is true. The VPC denies all other ingress.

resource "google_compute_firewall" "clients" {
  project       = var.network_project
  name          = "${var.name}-proxy-clients"
  network       = var.network
  direction     = "INGRESS"
  source_ranges = var.client_ranges
  target_tags   = [local.tag]
  allow {
    protocol = "tcp"
    ports    = [tostring(var.listen_port)]
  }
}

resource "google_compute_firewall" "health" {
  project       = var.network_project
  name          = "${var.name}-proxy-health"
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
  name          = "${var.name}-proxy-iap-ssh"
  network       = var.network
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = [local.tag]
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}
