# --- Multi-region overflow (https://jobvm.dev/docs/multi-region) ---
# When all options in var.region fail with a quota or capacity error, the
# controller launches a job without region= and zone= in the first overflow
# region that has room. A job with region= or zone= never moves.
#
# For each overflow region the module makes:
#   - a subnet in the JobVM network (or it uses existing_overflow_subnetworks),
#   - Cloud NAT (egress = nat; NAT is regional), or NAT VMs and a route
#     for the region tag (egress = self_nat, self_nat.tf),
#   - one instance template per arch (a regional template has the subnet of
#     its region).
# These stay in the home region: the controller, the Cloud Tasks queue, the
# cache bucket, the registry mirrors and the managed proxy pair. A VM in an
# overflow region reads them across regions, and Google charges
# inter-region data transfer for it. The firewall rules are global.

variable "overflow_regions" {
  description = "Overflow regions, in the order to try (https://jobvm.dev/docs/multi-region). A job without region= and zone= moves to the next region when all options in region fail with a quota or capacity error. Empty means no overflow. Use regions on the same continent as region: data between continents costs more."
  type        = list(string)
  default     = []
  validation {
    condition     = !contains(var.overflow_regions, var.region) && length(distinct(var.overflow_regions)) == length(var.overflow_regions)
    error_message = "overflow_regions must not contain region, and each region may appear once."
  }
}

variable "overflow_zones" {
  description = "Zones for each overflow region, in the order to try, for example { \"us-west1\" = [\"us-west1-a\", \"us-west1-b\"] }. A region without an entry uses all zones of the region that are UP."
  type        = map(list(string))
  default     = {}
}

variable "overflow_subnet_cidrs" {
  description = "The IP range of the subnet that the module makes in each overflow region, for example { \"us-west1\" = \"10.65.0.0/16\" }. A region without an entry gets 10.(65+N).0.0/16, where N is its position in overflow_regions. Not used with existing_subnetwork."
  type        = map(string)
  default     = {}
}

variable "existing_overflow_subnetworks" {
  description = "With existing_subnetwork: the subnet for each overflow region, as { REGION = \"projects/P/regions/REGION/subnetworks/S\" }. The subnets must be in the same VPC network as existing_subnetwork. Each overflow region needs an entry."
  type        = map(string)
  default     = {}
  validation {
    condition     = var.existing_subnetwork == null || alltrue([for r in var.overflow_regions : contains(keys(var.existing_overflow_subnetworks), r)])
    error_message = "With existing_subnetwork, existing_overflow_subnetworks needs a subnet for each region in overflow_regions."
  }
}

locals {
  overflow = toset(var.overflow_regions)
  overflow_subnets = {
    for r in var.overflow_regions : r => (local.create_network ? google_compute_subnetwork.overflow[r].id : data.google_compute_subnetwork.overflow[r].id)
  }
  overflow_cidrs = {
    for r in var.overflow_regions : r => (local.create_network ? google_compute_subnetwork.overflow[r].ip_cidr_range : data.google_compute_subnetwork.overflow[r].ip_cidr_range)
  }
  overflow_zones = {
    for r in var.overflow_regions : r => lookup(var.overflow_zones, r, sort(data.google_compute_zones.overflow[r].names))
  }
  overflow_templates = var.use_instance_templates ? {
    for p in setproduct(var.overflow_regions, keys(local.runner_templates)) : "${p[0]}/${p[1]}" => { region = p[0], arch = p[1] }
  } : {}
  # JOBVM_REGIONS: zones, subnet and templates of each overflow region.
  overflow_env = {
    for r in var.overflow_regions : r => {
      zones          = local.overflow_zones[r]
      subnetwork     = local.overflow_subnets[r]
      template_x64   = var.use_instance_templates ? google_compute_region_instance_template.overflow["${r}/x64"].id : ""
      template_arm64 = var.use_instance_templates ? google_compute_region_instance_template.overflow["${r}/arm64"].id : ""
    }
  }
}

data "google_compute_zones" "overflow" {
  for_each = local.overflow
  project  = var.project_id
  region   = each.key
  status   = "UP"
}

resource "google_compute_subnetwork" "overflow" {
  for_each                 = local.create_network ? local.overflow : toset([])
  project                  = var.project_id
  name                     = "${var.name}-runners-${each.key}"
  region                   = each.key
  network                  = google_compute_network.this[0].id
  ip_cidr_range            = lookup(var.overflow_subnet_cidrs, each.key, cidrsubnet("10.0.0.0/8", 8, 65 + index(var.overflow_regions, each.key)))
  private_ip_google_access = true
}

data "google_compute_subnetwork" "overflow" {
  for_each  = local.create_network ? toset([]) : local.overflow
  self_link = can(regex("^https://", var.existing_overflow_subnetworks[each.key])) ? var.existing_overflow_subnetworks[each.key] : "https://www.googleapis.com/compute/v1/${var.existing_overflow_subnetworks[each.key]}"
}

resource "google_compute_subnetwork_iam_member" "controller_overflow" {
  for_each   = !local.create_network && var.grant_subnet_access ? local.overflow : toset([])
  project    = data.google_compute_subnetwork.overflow[each.key].project
  region     = data.google_compute_subnetwork.overflow[each.key].region
  subnetwork = data.google_compute_subnetwork.overflow[each.key].name
  role       = "roles/compute.networkUser"
  member     = "serviceAccount:${google_service_account.controller.email}"
}

# Cloud NAT is regional: each overflow region needs its own router and NAT.
resource "google_compute_router" "overflow" {
  for_each = local.egress == "nat" ? local.overflow : toset([])
  project  = local.create_network ? var.project_id : data.google_compute_subnetwork.existing[0].project
  name     = var.name
  region   = each.key
  network  = local.network
}

resource "google_compute_router_nat" "overflow" {
  for_each                           = local.egress == "nat" ? local.overflow : toset([])
  project                            = google_compute_router.overflow[each.key].project
  name                               = var.name
  router                             = google_compute_router.overflow[each.key].name
  region                             = each.key
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = local.create_network ? "ALL_SUBNETWORKS_ALL_IP_RANGES" : "LIST_OF_SUBNETWORKS"
  dynamic "subnetwork" {
    for_each = local.create_network ? [] : [local.overflow_subnets[each.key]]
    content {
      name                    = subnetwork.value
      source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
    }
  }
  # The same port settings as the home NAT (main.tf).
  min_ports_per_vm               = 1024
  enable_dynamic_port_allocation = false
  tcp_time_wait_timeout_sec      = 30
}

# The same settings as google_compute_region_instance_template.runner
# (main.tf), in the overflow region and with its subnet. Keep the two
# blocks the same.
resource "google_compute_region_instance_template" "overflow" {
  for_each     = local.overflow_templates
  project      = var.project_id
  region       = each.value.region
  name_prefix  = "${var.name}-runner-${each.value.arch}-${each.value.region}-"
  description  = "JobVM runner VMs (${each.value.arch}) in the overflow region ${each.value.region}. The controller sets the machine type, zone, spot and the job fields."
  machine_type = local.runner_templates[each.value.arch].machine_type

  disk {
    boot         = true
    auto_delete  = true
    source_image = local.runner_templates[each.value.arch].image
    disk_size_gb = 75
    disk_type    = local.runner_templates[each.value.arch].disk_type

    dynamic "disk_encryption_key" {
      for_each = local.kms_key != "" ? [1] : []
      content {
        kms_key_self_link = local.kms_key
      }
    }
  }

  network_interface {
    subnetwork = local.overflow_subnets[each.value.region]
    dynamic "access_config" {
      for_each = local.egress == "external_ip" ? [1] : []
      content {}
    }
  }

  tags   = concat(var.network_tags, local.egress_tags[each.value.region])
  labels = merge(var.vm_labels, { jobvm = "runner", jobvm-install = lower(var.name) })
  metadata = merge({
    enable-oslogin         = "TRUE"
    block-project-ssh-keys = "TRUE"
  }, var.vm_metadata)

  service_account {
    email  = google_service_account.runner.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = var.vm_secure_boot
    enable_vtpm                 = var.vm_vtpm
    enable_integrity_monitoring = var.vm_vtpm
  }

  scheduling {
    automatic_restart   = false
    on_host_maintenance = "TERMINATE"
    preemptible         = false
    provisioning_model  = "STANDARD"
  }

  lifecycle {
    create_before_destroy = true
    # The provider allows a name_prefix of 54 characters at most.
    precondition {
      condition     = length("${var.name}-runner-${each.value.arch}-${each.value.region}-") <= 54
      error_message = "The instance template prefix ${var.name}-runner-${each.value.arch}-${each.value.region}- has more than 54 characters. Use a shorter name: the name and the overflow region together have 39 characters at most."
    }
  }
  depends_on = [google_project_service.apis]
}

output "overflow_subnets" {
  description = "The subnet of each overflow region (https://jobvm.dev/docs/multi-region). Empty without overflow_regions."
  value       = local.overflow_subnets
}
