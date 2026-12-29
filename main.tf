terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 7.0, < 8.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 7.0, < 8.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.11"
    }
    http = {
      source  = "hashicorp/http"
      version = ">= 3.4"
    }
  }
}

locals {
  manifest_mode  = var.github_auth == null
  github_secrets = local.manifest_mode ? [google_secret_manager_secret.github_app[0].secret_id, google_secret_manager_secret.setup_token[0].secret_id] : [var.github_auth.secret_id]
  zones          = length(var.zones) > 0 ? var.zones : [for z in ["a", "b", "c", "f"] : "${var.region}-${z}"]
  apis = concat([
    "compute.googleapis.com",
    "run.googleapis.com",
    "cloudtasks.googleapis.com",
    "cloudscheduler.googleapis.com",
    "secretmanager.googleapis.com",
    "iam.googleapis.com",
    "storage.googleapis.com",
    "logging.googleapis.com",
    ],
    var.billing_export_dataset != "" ? ["bigquery.googleapis.com"] : [],
    var.events_bigquery ? ["bigquery.googleapis.com"] : [],
    var.insights ? ["bigquery.googleapis.com"] : [],
    var.insights && var.insights_tables ? ["bigquerydatatransfer.googleapis.com"] : [],
    # signBlob: the keyless cache and the upload policy of the per-job
    # profile files (ebpf_profiling.tf).
    # The GitLab cache (gitlab.tf): the runner service account signs its
    # own URLs.
    local.cache_keyless || var.ebpf_profiles_bucket || local.gitlab_cache_on ? ["iamcredentials.googleapis.com"] : [],
    var.project_records ? ["monitoring.googleapis.com", "recommender.googleapis.com"] : [],
    # The signing key of the runtime attestations (runtime_attestation.tf).
    var.runtime_attestation && var.runtime_attestation_kms_key == null ? ["cloudkms.googleapis.com"] : [],
    # The IAP console service (console.tf).
    local.console_iap ? ["iap.googleapis.com"] : [],
    # The database of the console (console_database.tf).
    local.console_database_on ? ["firestore.googleapis.com"] : [],
  )
  # Keyless cache (https://jobvm.dev/docs/security): the runner service account gets no
  # access to the cache bucket. The controller signs one-object URLs.
  cache_keyless = var.enable_cache && var.cache_keyless
  # Expiry by last access (https://jobvm.dev/docs/cache). 0: off, the age rule only.
  cache_access_days = var.cache_expire_after_last_access_days
  cache_max_age     = local.cache_access_days > 0 ? var.cache_max_age_days : var.cache_retention_days
}

resource "google_project_service" "apis" {
  for_each           = toset(local.apis)
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# --- Identities -------------------------------------------------------------

# The controller creates and deletes runner VMs. It also signs the
# Cloud Tasks and Cloud Scheduler OIDC tokens that call it back.
resource "google_service_account" "controller" {
  project      = var.project_id
  account_id   = "${var.name}-controller"
  display_name = "JobVM controller"
}

# The runner VMs. CI jobs run with this identity, so it has only the
# permissions that the jobs need: logs, metrics and (only with
# cache_keyless = false) the cache bucket.
resource "google_service_account" "runner" {
  project      = var.project_id
  account_id   = "${var.name}-runner"
  display_name = "JobVM runner VMs"
}

resource "google_project_iam_member" "controller" {
  # roles/compute.viewer: compute.advice.capacity for the capacity advice
  # and compute.advice.capacityHistory for the spot history
  # (capacity_advice.tf). It is the narrowest predefined role with them.
  # roles/monitoring.viewer and roles/recommender.iamViewer: the records
  # of the project (project_records.tf); both are read only.
  # roles/compute.instanceAdmin.v1: only with narrow_compute_iam = false
  # (by default, narrow_compute_iam.tf has two custom roles in its place).
  for_each = toset(concat(
    var.narrow_compute_iam ? [] : ["roles/compute.instanceAdmin.v1"],
    ["roles/cloudtasks.enqueuer", "roles/logging.logWriter"],
    var.capacity_advice || var.spot_history ? ["roles/compute.viewer"] : [],
  var.project_records ? ["roles/monitoring.viewer", "roles/recommender.iamViewer"] : []))
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.controller.email}"
}

# The controller attaches the runner service account to the VMs.
resource "google_service_account_iam_member" "controller_uses_runner" {
  service_account_id = google_service_account.runner.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.controller.email}"
}

# The controller makes OIDC tokens for itself (Cloud Tasks callbacks).
resource "google_service_account_iam_member" "controller_acts_as_self" {
  service_account_id = google_service_account.controller.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_project_iam_member" "runner" {
  for_each = toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.runner.email}"
}

# --- Network ----------------------------------------------------------------
# Two network modes:
# - The module creates a VPC and a subnet (existing_subnetwork = null).
# - The runners use an existing subnet, also a Shared VPC subnet.
# Six egress modes (var.egress, https://jobvm.dev/docs/egress): "external_ip" (each VM
# gets an external IP; the default for a new network), "nat" (the module
# creates Cloud NAT), "managed_proxy" (the module creates a proxy pair with
# fixed egress IPs, egress_proxy.tf), "self_nat" (the module creates NAT VMs
# with fixed egress IPs, self_nat.tf), "proxy" (your HTTP proxy), "existing"
# (the network already has egress, for example your own NAT or a firewall
# appliance; the default for an existing subnet).

locals {
  create_network = var.existing_subnetwork == null
  egress         = var.egress != null ? var.egress : (var.external_ip || local.create_network ? "external_ip" : "existing")
  subnetwork     = local.create_network ? google_compute_subnetwork.runners[0].id : data.google_compute_subnetwork.existing[0].id
  network        = local.create_network ? google_compute_network.this[0].id : data.google_compute_subnetwork.existing[0].network
}

data "google_compute_subnetwork" "existing" {
  count     = local.create_network ? 0 : 1
  self_link = can(regex("^https://", var.existing_subnetwork)) ? var.existing_subnetwork : "https://www.googleapis.com/compute/v1/${var.existing_subnetwork}"
}

resource "google_compute_network" "this" {
  count                   = local.create_network ? 1 : 0
  project                 = var.project_id
  name                    = var.name
  auto_create_subnetworks = false
  depends_on              = [google_project_service.apis]
}

resource "google_compute_subnetwork" "runners" {
  count                    = local.create_network ? 1 : 0
  project                  = var.project_id
  name                     = "${var.name}-runners"
  region                   = var.region
  network                  = google_compute_network.this[0].id
  ip_cidr_range            = var.subnet_cidr
  private_ip_google_access = true
}

moved {
  from = google_compute_network.this
  to   = google_compute_network.this[0]
}

moved {
  from = google_compute_subnetwork.runners
  to   = google_compute_subnetwork.runners[0]
}

moved {
  from = google_compute_router.this
  to   = google_compute_router.this[0]
}

moved {
  from = google_compute_router_nat.this
  to   = google_compute_router_nat.this[0]
}

# With an existing subnet, the controller needs compute.subnetworks.use on
# it. For a Shared VPC subnet in a host project, set grant_subnet_access to
# true only if this Terraform identity can change IAM in the host project.
resource "google_compute_subnetwork_iam_member" "controller" {
  count      = !local.create_network && var.grant_subnet_access ? 1 : 0
  project    = data.google_compute_subnetwork.existing[0].project
  region     = data.google_compute_subnetwork.existing[0].region
  subnetwork = data.google_compute_subnetwork.existing[0].name
  role       = "roles/compute.networkUser"
  member     = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_compute_router" "this" {
  count   = local.egress == "nat" ? 1 : 0
  project = local.create_network ? var.project_id : data.google_compute_subnetwork.existing[0].project
  name    = var.name
  region  = var.region
  network = local.network
}

resource "google_compute_address" "nat" {
  count   = local.egress == "nat" ? var.nat_ip_count : 0
  project = local.create_network ? var.project_id : data.google_compute_subnetwork.existing[0].project
  name    = "${var.name}-nat-${count.index}"
  region  = var.region
}

resource "google_compute_router_nat" "this" {
  count                  = local.egress == "nat" ? 1 : 0
  project                = google_compute_router.this[0].project
  name                   = var.name
  router                 = google_compute_router.this[0].name
  region                 = var.region
  nat_ip_allocate_option = var.nat_ip_count > 0 ? "MANUAL_ONLY" : "AUTO_ONLY"
  nat_ips                = google_compute_address.nat[*].self_link
  # In a network that the module creates, NAT covers all subnets. In an
  # existing network, it covers only the runner subnet.
  source_subnetwork_ip_ranges_to_nat = local.create_network ? "ALL_SUBNETWORKS_ALL_IP_RANGES" : "LIST_OF_SUBNETWORKS"
  dynamic "subnetwork" {
    for_each = local.create_network ? [] : [local.subnetwork]
    content {
      name                    = subnetwork.value
      source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
    }
  }
  # Static port allocation. With dynamic allocation, a new VM's first
  # connections were dropped for up to 24 s (measured 2026-11-21), and the
  # runner then waited for TCP retries for up to 110 s.
  min_ports_per_vm               = 1024
  enable_dynamic_port_allocation = false
  # A closed connection holds its NAT port for this time. In this time,
  # the VM cannot use the port again for the same destination IP and
  # port. Thus a VM can open at most min_ports_per_vm connections to one
  # destination in this time; Cloud NAT drops the next ones
  # (OUT_OF_RESOURCES). The provider default is 120 s. A gateway that
  # gcloud or the console makes gets 30 s. Measured 2026-12-05: 1024
  # connections, then drops for 120 s (provider default) or 30 s.
  tcp_time_wait_timeout_sec = 30
}

# No ingress is open. IAP SSH is optional for debugging.
resource "google_compute_firewall" "iap_ssh" {
  count         = var.enable_iap_ssh ? 1 : 0
  project       = local.create_network ? var.project_id : data.google_compute_subnetwork.existing[0].project
  name          = "${var.name}-iap-ssh"
  network       = local.network
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = var.network_tags
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# SSH for one job: the controller adds the tag jobvm-ssh only to the VM of a
# job with the label key ssh=true. IAP checks roles/iap.tunnelResourceAccessor
# and OS Login checks roles/compute.osLogin or roles/compute.osAdminLogin.
resource "google_compute_firewall" "ssh_label" {
  count         = var.enable_ssh_label ? 1 : 0
  project       = local.create_network ? var.project_id : data.google_compute_subnetwork.existing[0].project
  name          = "${var.name}-ssh-label"
  network       = local.network
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["jobvm-ssh"]
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# --- Instance templates -----------------------------------------------------
# One regional template per arch with the static runner VM settings.
# The controller inserts each VM with
# sourceInstanceTemplate and sends only the per-job fields: name, zone,
# machine type, spot, per-job labels and metadata, and a boot disk or extra
# disks when the job needs them. A template is immutable: a change makes a
# new template (name_prefix) before Terraform deletes the old one, and the
# controller gets the new name in a new revision.
#
# The custom role NAME_controller_compute of the controller (default,
# narrow_compute_iam.tf) has compute.instanceTemplates.get and
# compute.instanceTemplates.useReadOnly (with narrow_compute_iam = false:
# roles/compute.instanceAdmin.v1).

locals {
  runner_templates = var.use_instance_templates ? {
    x64   = { image = local.image_x64, machine_type = "n2d-standard-2", disk_type = "pd-balanced" }
    arm64 = { image = local.image_arm64, machine_type = "c4a-standard-2", disk_type = "hyperdisk-balanced" }
  } : {}
}

resource "google_compute_region_instance_template" "runner" {
  for_each    = local.runner_templates
  project     = var.project_id
  region      = var.region
  name_prefix = "${var.name}-runner-${each.key}-"
  description = "JobVM runner VMs (${each.key}). The controller sets the machine type, zone, spot and the job fields."
  # The controller replaces the machine type for each job.
  machine_type = each.value.machine_type

  disk {
    boot         = true
    auto_delete  = true
    source_image = each.value.image
    disk_size_gb = 75
    disk_type    = each.value.disk_type

    dynamic "disk_encryption_key" {
      for_each = local.kms_key != "" ? [1] : []
      content {
        kms_key_self_link = local.kms_key
      }
    }
  }

  network_interface {
    subnetwork = local.subnetwork
    dynamic "access_config" {
      for_each = local.egress == "external_ip" ? [1] : []
      content {}
    }
  }

  # jobvm-install separates the VMs of several installs in one project
  # (https://jobvm.dev/docs/several-installs). With self_nat, the region
  # tag selects the NAT route of the region (self_nat.tf).
  tags   = concat(var.network_tags, local.egress_tags[var.region])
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

  # The controller sets the provisioning model, the termination action and
  # the max run duration for each job. These are the on-demand defaults.
  scheduling {
    automatic_restart   = false
    on_host_maintenance = "TERMINATE"
    preemptible         = false
    provisioning_model  = "STANDARD"
  }

  lifecycle {
    create_before_destroy = true
  }
  depends_on = [google_project_service.apis]
}

# --- Cache bucket -----------------------------------------------------------

resource "random_id" "bucket" {
  byte_length = 3
}

resource "google_storage_bucket" "cache" {
  count                       = var.enable_cache ? 1 : 0
  project                     = var.project_id
  name                        = "${var.name}-cache-${var.project_id}-${random_id.bucket.hex}"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true
  # CMEK (cmek.tf): the default key of new objects.
  dynamic "encryption" {
    for_each = local.kms_key != "" ? [1] : []
    content {
      default_kms_key_name = local.kms_key
    }
  }
  lifecycle_rule {
    condition {
      age            = 1
      matches_prefix = ["actions-cache/_uploads/"]
    }
    action {
      type = "Delete"
    }
  }
  # Expiry by last access (https://jobvm.dev/docs/cache): the cache server or the
  # controller sets customTime at save and on a restore hit.
  dynamic "lifecycle_rule" {
    for_each = local.cache_access_days > 0 ? [local.cache_access_days] : []
    content {
      condition {
        days_since_custom_time = lifecycle_rule.value
      }
      action {
        type = "Delete"
      }
    }
  }
  # The age limit: cache_max_age_days with the expiry by last access, else
  # cache_retention_days.
  lifecycle_rule {
    condition {
      age = local.cache_max_age
    }
    action {
      type = "Delete"
    }
  }
  depends_on = [google_project_service.apis, google_kms_crypto_key_iam_member.agents]
  lifecycle {
    precondition {
      condition     = var.cache_expire_after_last_access_days == 0 || var.cache_max_age_days >= var.cache_expire_after_last_access_days
      error_message = "cache_max_age_days must be at least cache_expire_after_last_access_days."
    }
  }
}

# Direct mode (cache_keyless = false): the cache server on the VM uses
# the runner service account. Job code can use it too (https://jobvm.dev/docs/security).
resource "google_storage_bucket_iam_member" "runner_cache" {
  count  = var.enable_cache && !var.cache_keyless ? 1 : 0
  bucket = google_storage_bucket.cache[0].name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.runner.email}"
}

# Keyless mode: the controller lists, composes and deletes cache objects,
# and it signs URLs for one object each (POST /cache/v1/).
resource "google_storage_bucket_iam_member" "controller_cache" {
  count  = local.cache_keyless ? 1 : 0
  bucket = google_storage_bucket.cache[0].name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.controller.email}"
}

# Keyless mode and the upload policy of the per-job profile files
# (ebpf_profiling.tf): a V4 signed URL or POST policy needs a signature of
# the controller service account (IAM signBlob on itself). Google keeps
# the key.
resource "google_service_account_iam_member" "controller_signs_as_self" {
  count              = local.cache_keyless || local.ebpf_profiles_on ? 1 : 0
  service_account_id = google_service_account.controller.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${google_service_account.controller.email}"
}

# --- Secrets ----------------------------------------------------------------

resource "random_password" "webhook" {
  length  = 40
  special = false
}

resource "google_secret_manager_secret" "webhook" {
  project   = var.project_id
  secret_id = "${var.name}-webhook-secret"
  replication {
    auto {}
  }
  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "webhook" {
  secret      = google_secret_manager_secret.webhook.id
  secret_data = random_password.webhook.result
}

# The GitHub App config (JSON). The setup page writes a new version.
resource "google_secret_manager_secret" "github_app" {
  count     = local.manifest_mode ? 1 : 0
  project   = var.project_id
  secret_id = "${var.name}-github-app"
  replication {
    auto {}
  }
  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "github_app_empty" {
  count       = local.manifest_mode ? 1 : 0
  secret      = google_secret_manager_secret.github_app[0].id
  secret_data = "{}"
  lifecycle {
    ignore_changes = [enabled]
  }
}

resource "google_secret_manager_secret_iam_member" "controller_writes_app" {
  count     = local.manifest_mode ? 1 : 0
  project   = var.project_id
  secret_id = google_secret_manager_secret.github_app[0].secret_id
  role      = "roles/secretmanager.secretVersionAdder"
  member    = "serviceAccount:${google_service_account.controller.email}"
}

resource "random_password" "setup_token" {
  count   = local.manifest_mode ? 1 : 0
  length  = 32
  special = false
}

resource "google_secret_manager_secret" "setup_token" {
  count     = local.manifest_mode ? 1 : 0
  project   = var.project_id
  secret_id = "${var.name}-setup-token"
  replication {
    auto {}
  }
  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "setup_token" {
  count       = local.manifest_mode ? 1 : 0
  secret      = google_secret_manager_secret.setup_token[0].id
  secret_data = random_password.setup_token[0].result
}

# The setup token is valid for 24 h after its creation. A new token (and
# a new 24 h) comes with:
#   terraform apply -replace='module.jobvm.random_password.setup_token[0]'
# (or tofu apply with OpenTofu)
# (https://jobvm.dev/docs/github-apps, "Open the setup page again").
resource "time_offset" "setup_token_expiry" {
  count        = local.manifest_mode ? 1 : 0
  offset_hours = 24
  triggers = {
    token = sha256(random_password.setup_token[0].result)
  }
}

resource "google_secret_manager_secret_iam_member" "controller" {
  for_each  = toset(concat([google_secret_manager_secret.webhook.secret_id], local.github_secrets))
  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.controller.email}"
}

# --- Cloud Tasks ------------------------------------------------------------

# Cloud Tasks keeps a deleted queue name reserved for up to 3 days. The
# suffix lets a reinstall with the same var.name work.
#
# Queue shards (tasks_queue_shards): Cloud Tasks sends about 1 task per
# second from one queue in a burst, and less after error answers. On a
# test install, a burst of 15 launch tasks waited up to 27 s in the queue;
# three test queues sent 3 tasks per second (a boot time test). The
# controller picks the queue of a task with a hash of the task name. This
# resource is shard 0 and keeps its name; launch_shard has the others. The
# shards in use share the dispatch limit of 100 open tasks, or of
# tasks_service_dispatches with the tasks service (tasks_service.tf).
# Each queue gets the limit over tasks_queue_shards, rounded up, so the
# shards in use allow at most tasks_queue_shards - 1 more: 100 over 3
# shards is 3 x 34 (102), and over 16 shards it is 16 x 7 (112). The
# check tasks_service_completion_slots uses these rounded sums. The
# unused queues get the same limit; they get no new task.
#
# The module always makes 16 launch queues and 16 completion queues (the
# largest tasks_queue_shards and tasks_completion_queue_shards). The
# controller uses the first tasks_queue_shards and the first
# tasks_completion_queue_shards of them (JOBVM_TASKS_QUEUE and
# JOBVM_TASKS_COMPLETION_QUEUE). Cloud Tasks blocks the name of a deleted
# queue for up to 3 days. Before, a lower value deleted queues, and a
# later higher value could not make them again: the apply stopped with an
# error. An unused queue gets no new task and costs nothing. A task that
# stays in an unused queue after a decrease still runs: each task has its
# own URL and OIDC token, and the queues have no target of their own.
locals {
  tasks_queue_max            = 16
  tasks_completion_queue_max = 16
  tasks_queue_concurrent     = ceil(local.tasks_dispatches / var.tasks_queue_shards)
  tasks_queue_ids            = join(",", slice(concat([google_cloud_tasks_queue.launch.id], google_cloud_tasks_queue.launch_shard[*].id), 0, var.tasks_queue_shards))
}

resource "google_cloud_tasks_queue" "launch" {
  project  = var.project_id
  name     = "${var.name}-tasks-${random_id.bucket.hex}"
  location = var.region
  rate_limits {
    max_dispatches_per_second = 50
    max_concurrent_dispatches = local.tasks_queue_concurrent
  }
  # The retry window must be longer than a deploy of a fix. The old window
  # (8 attempts, about 7 min) dropped launch tasks during an incident, and
  # the jobs stayed queued (2026-11-21). Cloud Tasks stops a task only when
  # both limits are reached: 20 attempts and 1 h. The interval doubles from
  # 5 s to 160 s, then stays at 300 s, so the window is about 70 min.
  # After the window, the reconciler of queued jobs (janitor) relaunches.
  retry_config {
    max_attempts       = 20
    max_retry_duration = "3600s"
    min_backoff        = "5s"
    max_backoff        = "300s"
    max_doublings      = 5
  }
  depends_on = [google_project_service.apis]
}

# The reconciler of queued jobs asks the queue if a launch task is still
# pending (cloudtasks.tasks.get). The grant is on this queue only. Without
# it, the controller uses a fixed time window (JOBVM_RECONCILE_TASK_WINDOW).
resource "google_cloud_tasks_queue_iam_member" "controller_viewer" {
  project  = var.project_id
  location = var.region
  name     = google_cloud_tasks_queue.launch.name
  role     = "roles/cloudtasks.viewer"
  member   = "serviceAccount:${google_service_account.controller.email}"
}

# Shards 1 to 15: the same settings as shard 0. The controller uses
# shards 1 to tasks_queue_shards - 1.
resource "google_cloud_tasks_queue" "launch_shard" {
  count    = local.tasks_queue_max - 1
  project  = var.project_id
  name     = "${var.name}-tasks-${random_id.bucket.hex}-${count.index + 1}"
  location = var.region
  rate_limits {
    max_dispatches_per_second = 50
    max_concurrent_dispatches = local.tasks_queue_concurrent
  }
  retry_config {
    max_attempts       = 20
    max_retry_duration = "3600s"
    min_backoff        = "5s"
    max_backoff        = "300s"
    max_doublings      = 5
  }
  depends_on = [google_project_service.apis]
}

resource "google_cloud_tasks_queue_iam_member" "controller_viewer_shard" {
  count    = local.tasks_queue_max - 1
  project  = var.project_id
  location = var.region
  name     = google_cloud_tasks_queue.launch_shard[count.index].name
  role     = "roles/cloudtasks.viewer"
  member   = "serviceAccount:${google_service_account.controller.email}"
}

# Completion queues (tasks_completion_queue_shards): the cleanup, swap,
# sticky and rerun tasks (providers/gcp/tasks.go, CompletionTask). On a
# test install, 49 % of the task answers were launch errors (HTTP 429 of the
# quota wait, HTTP 500 of insert quota errors). Cloud Tasks slowed the
# shared queues, and a cleanup waited 83 s (median) after the completed
# webhook. A cleanup after the janitor run lost its VM, and the job
# timeline was partial (a measurement of the cleanup delay). The
# completion tasks get no quota errors, so their queues stay fast.
#
# The completion queues have their own dispatch limit, in addition to the
# launch queues: a quarter of the launch limit (25 of 100, or 100 of 400
# with the tasks service), over the shards in use and rounded up as for
# the launch queues: 25 over 2 shards is 2 x 13 (26). The same install
# used 1.3 open completion dispatches on
# average (8,376 slot-seconds in 105 min). The settings are as for the
# launch queues: the same retry window, so a completion task survives a
# deploy of a fix. The project role roles/cloudtasks.enqueuer of the
# controller covers these queues. The module always makes 16 completion
# queues; the controller uses the first tasks_completion_queue_shards
# (see the launch queues above).
locals {
  tasks_completion_dispatches = ceil(local.tasks_dispatches / 4)
  tasks_completion_concurrent = ceil(local.tasks_completion_dispatches / var.tasks_completion_queue_shards)
  tasks_completion_queue_ids  = join(",", slice(google_cloud_tasks_queue.completion[*].id, 0, var.tasks_completion_queue_shards))
}

resource "google_cloud_tasks_queue" "completion" {
  count    = local.tasks_completion_queue_max
  project  = var.project_id
  name     = "${var.name}-done-${random_id.bucket.hex}-${count.index}"
  location = var.region
  rate_limits {
    max_dispatches_per_second = 50
    max_concurrent_dispatches = local.tasks_completion_concurrent
  }
  retry_config {
    max_attempts       = 20
    max_retry_duration = "3600s"
    min_backoff        = "5s"
    max_backoff        = "300s"
    max_doublings      = 5
  }
  depends_on = [google_project_service.apis]
}

resource "google_cloud_tasks_queue_iam_member" "controller_viewer_completion" {
  count    = local.tasks_completion_queue_max
  project  = var.project_id
  location = var.region
  name     = google_cloud_tasks_queue.completion[count.index].name
  role     = "roles/cloudtasks.viewer"
  member   = "serviceAccount:${google_service_account.controller.email}"
}

# --- Cloud Run --------------------------------------------------------------

# New IAM grants take up to a few minutes to take effect. Without this wait,
# the first webhook after an install failed with PermissionDenied on the
# task queue (seen twice, 2026-11-20 and 2026-11-21).
resource "time_sleep" "iam_propagation" {
  create_duration = "90s"
  triggers = {
    roles = join(",", concat([for m in google_project_iam_member.controller : m.role],
    google_project_iam_member.controller_compute[*].role, google_project_iam_member.controller_compute_named[*].role))
  }
}

# One resource for the controller service and the tasks service
# (tasks_service.tf): the two have one container template, so their
# environment cannot drift. local.run_services has the differences.
resource "google_cloud_run_v2_service" "run" {
  for_each            = local.run_services
  project             = var.project_id
  name                = each.value.name
  location            = var.region
  ingress             = each.value.ingress
  deletion_protection = false
  # jobvm doctor (gcp.installs) finds the other installs in the project with these labels.
  labels = { jobvm = each.key, jobvm-install = lower(var.name) }
  # Controller: GitHub calls /webhook without a Google token. The
  # controller checks the webhook HMAC signature and checks OIDC tokens on
  # /tasks itself. Tasks service: Cloud Run also checks the OIDC token
  # (roles/run.invoker for the controller service account only).
  invoker_iam_disabled = !each.value.iam_invoker
  iap_enabled          = each.value.iap ? true : null
  # The tasks keep the controller URL as the OIDC audience.
  custom_audiences = each.value.audiences

  template {
    service_account                  = google_service_account.controller.email
    timeout                          = each.value.timeout
    max_instance_request_concurrency = each.value.concurrency
    scaling {
      # controller_min_instances: warm instances of the controller service
      # for an install with bursts (https://jobvm.dev/docs/cost). The tasks service keeps 0.
      min_instance_count = each.key == "controller" ? var.controller_min_instances : 0
      max_instance_count = each.value.max_instances
    }
    containers {
      image = local.controller_image
      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle = true
        # More CPU during the start and 10 s after it. A new instance
        # answers its first request earlier.
        startup_cpu_boost = true
      }
      dynamic "startup_probe" {
        # The warm-up of a new controller instance:
        # /healthz/startup answers 200 after it, else 503. 240 x 1 s is
        # 240 s, the same limit as the default TCP probe. The time before
        # the controller listens counts too. Controller service only.
        for_each = var.controller_startup_probe && each.key == "controller" ? [1] : []
        content {
          initial_delay_seconds = 0
          timeout_seconds       = 1
          period_seconds        = 1
          failure_threshold     = 240
          http_get {
            path = "/healthz/startup"
          }
        }
      }
      dynamic "ports" {
        # The Docker layer cache gate (docker_cache.tf): end-to-end HTTP/2.
        # An HTTP/1 request body has a limit of 32 MiB on Cloud Run, and a
        # layer push is larger. The controller serves HTTP/1 and h2c. The
        # gate is on the controller service only.
        for_each = local.docker_cache_gate && each.key == "controller" ? [1] : []
        content {
          name           = "h2c"
          container_port = 8080
        }
      }
      dynamic "env" {
        # The tasks service serves /tasks/* only (tasks_service.tf);
        # the console service serves /console behind IAP (console.tf).
        for_each = each.key == "controller" ? [] : [each.key]
        content {
          name  = "JOBVM_ROLE"
          value = env.value
        }
      }
      env {
        # The release version (https://jobvm.dev/docs/upgrade). The controller puts it in
        # the VM metadata when its image has no version.
        name  = "JOBVM_VERSION"
        value = var.jobvm_version
      }
      env {
        name  = "JOBVM_PROJECT"
        value = var.project_id
      }
      env {
        # The install ID: the VM name prefix and the label jobvm-install.
        name  = "JOBVM_INSTALL"
        value = var.name
      }
      env {
        # The actor setting of the events (events.tf, insights_actor).
        name  = "JOBVM_INSIGHTS_ACTOR"
        value = var.insights_actor
      }
      env {
        name  = "JOBVM_INSIGHTS_ACTOR_SALT"
        value = random_id.actor_salt.hex
      }
      env {
        # The origin value of the events and the cost lines (events.tf).
        # A sensitive value hides each changed env block in a plan. With
        # nonsensitive, a plan hides this block while it does not change.
        name  = "JOBVM_EVENT_ORIGIN_TOKEN"
        value = local.event_origin_on ? nonsensitive(random_password.event_origin.result) : ""
      }
      env {
        name  = "JOBVM_EVENT_ORIGIN_SINCE"
        value = time_offset.event_origin.rfc3339
      }
      env {
        name  = "JOBVM_REGION"
        value = var.region
      }
      env {
        name  = "JOBVM_ZONES"
        value = join(",", local.zones)
      }
      env {
        name  = "JOBVM_SUBNETWORK"
        value = local.subnetwork
      }
      env {
        # CMEK of the disks and images that the controller makes (cmek.tf).
        name  = "JOBVM_KMS_KEY"
        value = local.kms_key
      }
      dynamic "env" {
        # Overflow regions (overflow.tf, https://jobvm.dev/docs/multi-region).
        for_each = length(var.overflow_regions) > 0 ? {
          JOBVM_REGIONS          = jsonencode(local.overflow_env)
          JOBVM_OVERFLOW_REGIONS = join(",", var.overflow_regions)
        } : {}
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        for_each = contains(["proxy", "managed_proxy"], local.egress) ? { JOBVM_HTTP_PROXY = local.http_proxy, JOBVM_NO_PROXY = local.no_proxy } : {}
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        # Serverless runners (serverless.tf).
        for_each = local.serverless_shapes_env != "" ? [local.serverless_shapes_env] : []
        content {
          name  = "JOBVM_SERVERLESS_SHAPES"
          value = env.value
        }
      }
      dynamic "env" {
        # The serverless queues that the controller uses, comma-separated:
        # the first serverless_queue_shards of the 16 queues
        # (serverless.tf).
        for_each = local.serverless_service ? [join(",", slice(google_cloud_tasks_queue.serverless[*].id, 0, var.serverless_queue_shards))] : []
        content {
          name  = "JOBVM_SERVERLESS_QUEUE"
          value = env.value
        }
      }
      dynamic "env" {
        # The pre-scale of the serverless services (serverless.tf).
        for_each = local.serverless_service && var.serverless_prescale ? [1] : []
        content {
          name  = "JOBVM_SERVERLESS_PRESCALE"
          value = "true"
        }
      }
      dynamic "env" {
        # The seal key of the serverless JIT configs (serverless.tf).
        for_each = local.serverless ? [1] : []
        content {
          name = "JOBVM_SERVERLESS_SEAL_KEY"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.serverless_seal[0].secret_id
              version = "latest"
            }
          }
        }
      }
      dynamic "env" {
        # The seal key rotation (serverless.tf, serverless_seal_rotation):
        # the period, the secret, and the version of Terraform that the
        # cleanup keeps.
        for_each = local.serverless && var.serverless_seal_rotation ? {
          JOBVM_SERVERLESS_SEAL_ROTATION     = "24h"
          JOBVM_SERVERLESS_SEAL_SECRET       = google_secret_manager_secret.serverless_seal[0].secret_id
          JOBVM_SERVERLESS_SEAL_KEEP_VERSION = google_secret_manager_secret_version.serverless_seal[0].version
        } : {}
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        # Registry mirrors (registries.tf).
        for_each = local.registry_mirrors_env != "" ? [local.registry_mirrors_env] : []
        content {
          name  = "JOBVM_REGISTRY_MIRRORS"
          value = env.value
        }
      }
      dynamic "env" {
        # Docker layer cache (docker_cache.tf, https://jobvm.dev/docs/docker-cache). With
        # the gate, JOBVM_DOCKER_CACHE_GATE too, and
        # JOBVM_DOCKER_CACHE_FORK_WRITES with docker_layer_cache_fork_writes.
        for_each = local.docker_cache_repo != "" ? merge({ JOBVM_DOCKER_CACHE = local.docker_cache_repo }, var.docker_layer_cache_all_jobs ? { JOBVM_DOCKER_CACHE_ALL_JOBS = "true" } : {}, local.docker_cache_gate ? { JOBVM_DOCKER_CACHE_GATE = local.docker_cache_gate_repo } : {}, local.docker_cache_gate && var.docker_layer_cache_fork_writes ? { JOBVM_DOCKER_CACHE_FORK_WRITES = "true" } : {}) : {}
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        # The automatic Docker layer cache and its backend (docker_cache.tf,
        # https://jobvm.dev/docs/docker-cache, "Automatic cache"). Always set: the
        # controller default differs from the Terraform default.
        for_each = { JOBVM_DOCKER_CACHE_AUTO = tostring(local.docker_cache_auto), JOBVM_DOCKER_CACHE_BACKEND = var.docker_layer_cache_backend }
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        # self_nat: the region tag that selects the NAT route of each region
        # (self_nat.tf). The controller adds it to each runner VM.
        for_each = local.self_nat ? [jsonencode(local.egress_tags)] : []
        content {
          name  = "JOBVM_REGION_TAGS"
          value = env.value
        }
      }
      dynamic "env" {
        # private_egress = self_nat: the egress of private=true jobs
        # (self_nat.tf). The controller gives such a VM no external IP and
        # the route tag of its region. Without it, a private job fails fast.
        for_each = local.private_self_nat ? { JOBVM_PRIVATE_EGRESS = "self_nat", JOBVM_PRIVATE_REGION_TAGS = jsonencode(local.private_tags) } : {}
        content {
          name  = env.key
          value = env.value
        }
      }
      env {
        # Not read by the controller: jobvm doctor checks this egress mode.
        name  = "JOBVM_EGRESS"
        value = local.egress
      }
      env {
        name  = "JOBVM_RUNNER_SA"
        value = google_service_account.runner.email
      }
      env {
        name  = "JOBVM_EXTERNAL_IP"
        value = tostring(local.egress == "external_ip")
      }
      env {
        # The Shielded VM vTPM of a VM without an instance template (vm_vtpm).
        name  = "JOBVM_VM_VTPM"
        value = tostring(var.vm_vtpm)
      }
      env {
        name  = "JOBVM_NETWORK_TAGS"
        value = join(",", var.network_tags)
      }
      env {
        name  = "JOBVM_INSTANCE_TEMPLATE_X64"
        value = var.use_instance_templates ? google_compute_region_instance_template.runner["x64"].id : ""
      }
      env {
        name  = "JOBVM_INSTANCE_TEMPLATE_ARM64"
        value = var.use_instance_templates ? google_compute_region_instance_template.runner["arm64"].id : ""
      }
      env {
        name  = "JOBVM_IMAGE_X64"
        value = local.image_x64
      }
      env {
        name  = "JOBVM_IMAGE_ARM64"
        value = local.image_arm64
      }
      env {
        # Raw image paths for image=PATH. The aliases are in JOBVM_CATALOG.
        name  = "JOBVM_IMAGE_PATHS"
        value = join(",", var.allowed_image_paths)
      }
      env {
        name  = "JOBVM_RUNNER_VERSION"
        value = var.runner_version
      }
      env {
        # The GitHub host: GitHub Enterprise Server or GHE.com.
        name  = "JOBVM_GITHUB_HOST"
        value = var.github_host
      }
      env {
        name  = "JOBVM_RUNNER_DOWNLOAD_URL"
        value = var.runner_download_url
      }
      env {
        name  = "JOBVM_RUNNER_SCOPE"
        value = var.runner_scope
      }
      env {
        name  = "JOBVM_RUNNER_GROUP_ID"
        value = tostring(var.runner_group_id)
      }
      env {
        name  = "JOBVM_ALLOWED_OWNERS"
        value = join(",", var.allowed_owners)
      }
      env {
        name  = "JOBVM_ALLOWED_PUBLIC_REPOS"
        value = join(",", var.allowed_public_repos)
      }
      env {
        name  = "JOBVM_FORK_PRS"
        value = tostring(var.fork_prs)
      }
      env {
        name  = "JOBVM_FORK_PRS_REPOS"
        value = join(",", var.fork_prs_repos)
      }
      env {
        name  = "JOBVM_FORK_MAX_VCPUS"
        value = tostring(var.fork_max_vcpus)
      }
      env {
        name  = "JOBVM_FORK_MAX_CONCURRENT"
        value = tostring(var.fork_max_concurrent)
      }
      env {
        name  = "JOBVM_FORK_MAX_RUN_MINUTES"
        value = tostring(var.fork_max_run_minutes)
      }
      env {
        name  = "JOBVM_FORK_EGRESS_ALLOW"
        value = join(",", var.fork_egress_allow)
      }
      dynamic "env" {
        # A service account per repository (repo_service_accounts.tf,
        # https://jobvm.dev/docs/cloud-access). The value has e-mails only, no secrets.
        for_each = length(var.repo_service_accounts) > 0 ? [jsonencode(var.repo_service_accounts)] : []
        content {
          name  = "JOBVM_REPO_SERVICE_ACCOUNTS"
          value = env.value
        }
      }
      dynamic "env" {
        # Service account -> its own Docker layer cache repository
        # (docker_cache.tf).
        for_each = length(local.docker_cache_accounts) > 0 ? [jsonencode(local.docker_cache_accounts)] : []
        content {
          name  = "JOBVM_DOCKER_CACHE_ACCOUNTS"
          value = env.value
        }
      }
      dynamic "env" {
        for_each = var.env != "" ? [var.env] : []
        content {
          name  = "JOBVM_ENV"
          value = env.value
        }
      }
      env {
        name  = "JOBVM_CACHE_BUCKET"
        value = var.enable_cache ? google_storage_bucket.cache[0].name : ""
      }
      env {
        # Keyless cache: the controller serves /cache/v1/ and the VMs get
        # the metadata jobvm-cache-sign-url (cache_keyless).
        name  = "JOBVM_CACHE_KEYLESS"
        value = tostring(local.cache_keyless)
      }
      env {
        name  = "JOBVM_CACHE_SIGNER_SA"
        value = local.cache_keyless ? google_service_account.controller.email : ""
      }
      env {
        name  = "JOBVM_CACHE_BUNDLE"
        value = var.enable_cache ? "gs://${google_storage_bucket.artifacts.name}/jobvm-cache/${var.cache_bundle_version != "" ? var.cache_bundle_version : var.jobvm_version}/jobvm-cache-{arch}.tar.gz" : ""
      }
      env {
        name  = "JOBVM_STATE_BUCKET"
        value = google_storage_bucket.artifacts.name
      }
      env {
        # The bundle copy from the public release (release.tf).
        name  = "JOBVM_RELEASE_BASE_URL"
        value = var.release_base_url
      }
      env {
        # The bundle hash check of the VM agent on the VMs (release.tf).
        name  = "JOBVM_BUNDLE_HASH_CHECK"
        value = var.bundle_hash_check
      }
      env {
        name  = "JOBVM_SPOT_STRATEGY"
        value = var.spot_strategy
      }
      env {
        name  = "JOBVM_OPTIMIZE_DEFAULT"
        value = var.optimize_default
      }
      env {
        name  = "JOBVM_CPU_AUTO_MAX"
        value = tostring(var.cpu_auto_max)
      }
      env {
        name  = "JOBVM_DISK_DEFAULT"
        value = var.disk_default
      }
      env {
        name  = "JOBVM_DISK_DEFAULT_GB"
        value = tostring(var.disk_default_gb)
      }
      env {
        name  = "JOBVM_DISK_DEFAULT_IOPS"
        value = tostring(var.disk_default_iops)
      }
      env {
        name  = "JOBVM_DISK_DEFAULT_MBPS"
        value = tostring(var.disk_default_mbps)
      }
      env {
        name  = "JOBVM_DISK_FAST_IOPS"
        value = tostring(var.disk_fast_iops)
      }
      env {
        name  = "JOBVM_DISK_FAST_MBPS"
        value = tostring(var.disk_fast_mbps)
      }
      env {
        name  = "JOBVM_MACHINE_FALLBACK"
        value = var.machine_fallback
      }
      env {
        name  = "JOBVM_DEFAULT_FAMILIES_X64"
        value = join(",", var.default_families_x64)
      }
      env {
        name  = "JOBVM_DEFAULT_FAMILIES_ARM64"
        value = join(",", var.default_families_arm64)
      }
      env {
        # Capacity advice (capacity_advice.tf, https://jobvm.dev/docs/capacity-advice).
        name  = "JOBVM_CAPACITY_ADVICE"
        value = tostring(var.capacity_advice)
      }
      env {
        name  = "JOBVM_CAPACITY_ADVICE_INTERVAL"
        value = var.capacity_advice_interval
      }
      env {
        name  = "JOBVM_CAPACITY_ADVICE_THRESHOLD"
        value = tostring(var.capacity_advice_threshold)
      }
      env {
        name  = "JOBVM_SPOT_FLIP_THRESHOLD"
        value = var.spot_flip_threshold == 0 ? "off" : tostring(var.spot_flip_threshold)
      }
      env {
        name  = "JOBVM_SPOT_FLIP_WINDOW"
        value = var.spot_flip_window
      }
      env {
        name  = "JOBVM_SPOT_FLIP_COOLDOWN"
        value = var.spot_flip_cooldown
      }
      env {
        name  = "JOBVM_SPOT_RETRY"
        value = var.spot_retry
      }
      env {
        name  = "JOBVM_SPOT_MAX_ATTEMPTS"
        value = tostring(var.spot_max_attempts)
      }
      env {
        # The re-run of a job whose runner the controller deleted (opt-in).
        name  = "JOBVM_DELETED_RUNNER_RERUN"
        value = tostring(var.deleted_runner_rerun)
      }
      env {
        # The 120 s preemption notice of spot VMs (https://jobvm.dev/docs/spot-notice).
        name  = "JOBVM_SPOT_PREEMPTION_NOTICE"
        value = tostring(var.spot_preemption_notice)
      }
      env {
        # The early event vm.preempt_notice (opt-in).
        name  = "JOBVM_SPOT_EARLY_NOTICE"
        value = tostring(var.spot_early_notice)
      }
      env {
        # The daily spot history of Google (capacity_advice.tf).
        name  = "JOBVM_SPOT_HISTORY"
        value = tostring(var.spot_history)
      }
      env {
        # The NAT, disk and IAM records of the project (project_records.tf).
        name  = "JOBVM_PROJECT_RECORDS"
        value = tostring(var.project_records)
      }
      env {
        name  = "JOBVM_INSERT_HEDGE_AFTER"
        value = var.insert_hedge_after
      }
      env {
        name  = "JOBVM_REGIONAL_INSERT"
        value = tostring(var.regional_insert)
      }
      env {
        name  = "JOBVM_REGIONAL_HEDGE_AFTER"
        value = var.regional_hedge_after
      }
      env {
        name  = "JOBVM_IMAGE_WARMUP"
        value = tostring(var.image_warmup)
      }
      env {
        name  = "JOBVM_IMAGE_WARMUP_MINUTES"
        value = tostring(var.image_warmup_minutes)
      }
      env {
        name  = "JOBVM_SLOW_START_FAILOVER"
        value = var.slow_start_failover
      }
      env {
        name  = "JOBVM_PRESTART"
        value = var.prestart
      }
      env {
        name  = "JOBVM_PRESTART_IDLE_LIMIT"
        value = var.prestart_idle_limit
      }
      env {
        name  = "JOBVM_PRESTART_MAX_PER_RUN"
        value = tostring(var.prestart_max_per_run)
      }
      env {
        name  = "JOBVM_PRESTART_MAX_VMS"
        value = tostring(var.prestart_max_vms)
      }
      env {
        # Not read by the controller: jobvm doctor finds the dataset here.
        name  = "JOBVM_BILLING_DATASET"
        value = var.billing_export_dataset
      }
      env {
        name  = "JOBVM_QUOTA_FORECAST"
        value = tostring(var.quota_forecast)
      }
      env {
        name = "JOBVM_QUOTA_FORECAST_THRESHOLD"
        # alerts = null or quota_ratio = 0 (the alert off): the default 0.8.
        value = tostring(try(var.alerts.quota_ratio, 0) > 0 ? var.alerts.quota_ratio : 0.8)
      }
      env {
        # Not read by the controller: jobvm cost --real and the doctor
        # find the view of the real cost per job here (cost_view.tf).
        name  = "JOBVM_BILLING_VIEW"
        value = local.job_cost_view
      }
      env {
        # Not read by the controller: the doctor check gcp.billing-export
        # finds the export table here when it is in another dataset
        # (cost_view.tf). Empty without billing_export_table.
        name  = "JOBVM_BILLING_TABLE"
        value = local.billing_export_source
      }
      env {
        # The doctor check gcp.insights-coverage reads the view
        # coverage_daily here (insights.tf), and the optimizer reads the
        # view events (optimizer_source.tf). Empty with insights = false.
        name  = "JOBVM_INSIGHTS_DATASET"
        value = var.insights ? "${var.project_id}.${local.insights_dataset}" : ""
      }
      env {
        # gcp.insights-coverage checks the last day of job_facts_table
        # when it is true; the optimizer source auto uses BigQuery only
        # when it is true (optimizer_source.tf).
        name  = "JOBVM_INSIGHTS_TABLES"
        value = tostring(local.insights_tables)
      }
      env {
        name  = "JOBVM_DEFAULT_ISOLATION"
        value = var.default_isolation
      }
      env {
        name  = "JOBVM_ISOLATION_LOCK"
        value = tostring(var.isolation_lock)
      }
      env {
        name  = "JOBVM_STRICT_EGRESS"
        value = var.strict_egress
      }
      env {
        name  = "JOBVM_STRICT_EGRESS_ALLOW"
        value = join(",", var.strict_egress_allow)
      }
      env {
        name  = "JOBVM_CACHE_BIND_WRITE_REF"
        value = tostring(var.cache_bind_write_ref)
      }
      env {
        name  = "JOBVM_ORG_SCOPE_CACHE"
        value = tostring(var.org_scope_cache)
      }
      env {
        name  = "JOBVM_VM_ZRAM"
        value = var.vm_zram
      }
      env {
        # Build tool caches (https://jobvm.dev/docs/build-caches). Empty: "none" in the controller.
        name  = "JOBVM_BUILD_CACHES"
        value = join(",", var.build_caches)
      }
      env {
        # When a job uses the JobVM cache (https://jobvm.dev/docs/cache).
        name  = "JOBVM_CACHE_MODE"
        value = var.cache_mode
      }
      env {
        # The gRPC client of the cache server, direct mode only (https://jobvm.dev/docs/cache, "Throughput").
        name  = "JOBVM_CACHE_GCS_GRPC"
        value = tostring(var.cache_gcs_grpc)
      }
      env {
        # The archive of an actions/cache save in RAM, and the minimum RAM of the VM (https://jobvm.dev/docs/cache, "Throughput").
        name  = "JOBVM_CACHE_ARCHIVE_RAM"
        value = tostring(var.cache_archive_ram)
      }
      env {
        name  = "JOBVM_CACHE_ARCHIVE_RAM_MIN_MIB"
        value = tostring(var.cache_archive_ram_min_mib)
      }
      env {
        # Expiry by last access: a restore hit patches customTime (https://jobvm.dev/docs/cache).
        name  = "JOBVM_CACHE_TOUCH"
        value = tostring(var.enable_cache && local.cache_access_days > 0)
      }
      env {
        # Git checkout cache.
        name  = "JOBVM_GIT_CACHE"
        value = tostring(var.git_cache)
      }
      env {
        name  = "JOBVM_GIT_CACHE_MAX_MIB"
        value = tostring(var.git_cache_max_mib)
      }
      env {
        name  = "JOBVM_GIT_CACHE_RESTORE_CHECK"
        value = tostring(var.git_cache_restore_check)
      }
      env {
        name  = "JOBVM_GIT_CACHE_RESTORE_MAX_MIB"
        value = tostring(var.git_cache_restore_max_mib)
      }
      # Telemetry (monitoring.tf, https://jobvm.dev/docs/observability).
      env {
        name  = "JOBVM_TELEMETRY"
        value = var.telemetry
      }
      env {
        name  = "JOBVM_VM_TELEMETRY"
        value = var.vm_telemetry
      }
      env {
        name  = "JOBVM_VM_OTLP_ENDPOINT"
        value = var.vm_otlp_endpoint == null ? "" : var.vm_otlp_endpoint
      }
      # >>> jobvm-otelcol: VM collector and VM logs (otelcol.tf) >>>
      dynamic "env" {
        for_each = local.otelcol_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # <<< jobvm-otelcol <<<
      # The gateway eBPF binary for the bundle copy (gateway_ebpf.tf).
      dynamic "env" {
        for_each = local.gateway_ebpf_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # Spend limits, caps and the budget stop (spend.tf).
      dynamic "env" {
        for_each = local.spend_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # The soft job limit of the job usage meter (usage.tf).
      dynamic "env" {
        for_each = local.usage_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # The canary jobs (canary.tf).
      dynamic "env" {
        for_each = local.canary_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # The GitLab intake, preview (gitlab.tf).
      dynamic "env" {
        for_each = local.gitlab_env
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        for_each = local.gitlab_secret_env
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value
              version = "latest"
            }
          }
        }
      }
      # The license lease refresh (license.tf).
      dynamic "env" {
        for_each = local.license_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # The facts of the console page Open alerts, and the summary of the
      # week (console_reports.tf).
      dynamic "env" {
        for_each = local.console_reports_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # The license ID is sensitive (license.tf): only the condition is
      # not sensitive, so that the plan does not show the value.
      dynamic "env" {
        for_each = nonsensitive(var.license_id != "") ? [1] : []
        content {
          name  = "JOBVM_LICENSE_ID"
          value = var.license_id
        }
      }
      # The eBPF plugin defaults and the vendor telemetry (vendor_telemetry.tf).
      dynamic "env" {
        for_each = local.vendortel_env
        content {
          name  = env.key
          value = env.value
        }
      }
      # Cloud Profiler, opt-in (profiler.tf).
      dynamic "env" {
        for_each = local.profiler_env
        content {
          name  = env.key
          value = env.value
        }
      }
      env {
        name  = "JOBVM_IDLE_LIMIT"
        value = var.idle_limit
      }
      env {
        name  = "JOBVM_FREE_STOP_AFTER"
        value = var.free_runner_stop_after
      }
      env {
        name  = "JOBVM_SWAP_NEW_RUNNER_DELAY"
        value = var.swap_new_runner_delay
      }
      env {
        name  = "JOBVM_STICKY_SAVE_GAP"
        value = var.sticky_save_gap
      }
      env {
        name  = "JOBVM_STICKY_MAX_SAVES"
        value = tostring(var.sticky_max_saves)
      }
      env {
        name  = "JOBVM_STICKY_BRANCH_LINEAGES"
        value = tostring(var.sticky_branch_lineages)
      }
      env {
        name  = "JOBVM_STICKY_SAVE_ALWAYS"
        value = tostring(var.sticky_save_always)
      }
      env {
        name  = "JOBVM_STICKY_MAX_REPO_GB"
        value = tostring(var.sticky_max_repo_gb)
      }
      env {
        name  = "JOBVM_STICKY_UNUSED_DAYS"
        value = tostring(var.sticky_unused_days)
      }
      env {
        name  = "JOBVM_FAIL_FAST"
        value = tostring(var.fail_fast)
      }
      env {
        name  = "JOBVM_RUNSON_LABELS"
        value = tostring(var.runson_labels)
      }
      env {
        name  = "JOBVM_PLAIN_LABELS"
        value = jsonencode(var.plain_labels)
      }
      env {
        name  = "JOBVM_REPO_CONFIG"
        value = tostring(var.repo_config)
      }
      env {
        name  = "JOBVM_WAIT_CHECK_RUN"
        value = tostring(var.wait_check_run)
      }
      env {
        name  = "JOBVM_REPO_CONFIG_SCRIPTS"
        value = tostring(var.repo_config_scripts)
      }
      env {
        name  = "JOBVM_TASKS_QUEUE"
        value = local.tasks_queue_ids
      }
      env {
        # The queues of the cleanup, swap, sticky, rerun, cancelstop, freestop and prestart-expire tasks.
        name  = "JOBVM_TASKS_COMPLETION_QUEUE"
        value = local.tasks_completion_queue_ids
      }
      env {
        name  = "JOBVM_TASKS_SA"
        value = google_service_account.controller.email
      }
      env {
        # The service URL is known only after the first create. The
        # deterministic URL form is used: https://NAME-PROJECTNUMBER.REGION.run.app
        name  = "JOBVM_SERVICE_URL"
        value = local.controller_url
      }
      dynamic "env" {
        # The task requests go to the tasks service (tasks_service.tf).
        # Empty: to JOBVM_SERVICE_URL.
        for_each = var.tasks_service ? [1] : []
        content {
          name  = "JOBVM_TASKS_URL"
          value = local.tasks_url
        }
      }
      env {
        name = "JOBVM_WEBHOOK_SECRET"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.webhook.secret_id
            version = "latest"
          }
        }
      }
      dynamic "env" {
        for_each = !local.manifest_mode && try(var.github_auth.app_id, "") != "" ? [1] : []
        content {
          name  = "GITHUB_APP_ID"
          value = var.github_auth.app_id
        }
      }
      dynamic "env" {
        for_each = local.manifest_mode ? [] : [1]
        content {
          name = try(var.github_auth.app_id, "") != "" ? "GITHUB_APP_PRIVATE_KEY" : "GITHUB_TOKEN"
          value_source {
            secret_key_ref {
              secret  = var.github_auth.secret_id
              version = "latest"
            }
          }
        }
      }
      dynamic "env" {
        for_each = local.manifest_mode ? [1] : []
        content {
          name = "JOBVM_GITHUB_APP"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.github_app[0].secret_id
              version = "latest"
            }
          }
        }
      }
      dynamic "env" {
        for_each = local.manifest_mode ? [1] : []
        content {
          name = "JOBVM_SETUP_TOKEN"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.setup_token[0].secret_id
              version = "latest"
            }
          }
        }
      }
      dynamic "env" {
        # The end of the setup token. A new value makes a new revision, so
        # the new instances also read the new token version.
        for_each = local.manifest_mode ? [1] : []
        content {
          name  = "JOBVM_SETUP_TOKEN_EXPIRES"
          value = time_offset.setup_token_expiry[0].rfc3339
        }
      }
      dynamic "env" {
        for_each = local.manifest_mode ? [1] : []
        content {
          name  = "JOBVM_SETUP_PAGE"
          value = var.setup_page
        }
      }
      dynamic "env" {
        for_each = local.manifest_mode ? [1] : []
        content {
          name  = "JOBVM_APP_SECRET"
          value = google_secret_manager_secret.github_app[0].id
        }
      }
      dynamic "env" {
        # The admin console (console.tf).
        for_each = local.console_on ? [1] : []
        content {
          name  = "JOBVM_CONSOLE"
          value = "true"
        }
      }
      dynamic "env" {
        for_each = var.enable_console ? [1] : []
        content {
          name = "JOBVM_CONSOLE_TOKEN"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.console_token[0].secret_id
              version = "latest"
            }
          }
        }
      }
      dynamic "env" {
        # A new console token makes a new revision. Without it, the running
        # instances keep the old token, its sessions and its passkeys.
        for_each = var.enable_console ? [1] : []
        content {
          name  = "JOBVM_CONSOLE_TOKEN_VERSION"
          value = google_secret_manager_secret_version.console_token[0].version
        }
      }
      dynamic "env" {
        for_each = local.console_iap ? [1] : []
        content {
          name  = "JOBVM_CONSOLE_IAP_URL"
          value = local.console_url
        }
      }
      env {
        # Runner presets, fleets and images (fleets.tf).
        name  = "JOBVM_CATALOG"
        value = local.catalog_json
      }
      dynamic "env" {
        for_each = var.scale_set_token_secret_id == null ? [] : [1]
        content {
          name = "JOBVM_SCALESET_TOKEN"
          value_source {
            secret_key_ref {
              secret  = var.scale_set_token_secret_id
              version = "latest"
            }
          }
        }
      }
      env {
        # GitHub App names are unique on GitHub and have 34 characters at most.
        # A second install in the project needs another App name. The
        # controller cuts a longer name and adds a short hash of the full
        # name (setup.FitAppName), so two long project IDs get two names.
        name  = "JOBVM_APP_NAME"
        value = var.name == "jobvm" ? "JobVM ${var.project_id}" : "JobVM ${var.name} ${var.project_id}"
      }
      dynamic "env" {
        # Worker pools (worker_pools.tf).
        for_each = length(var.worker_pools) > 0 ? [local.worker_pools_env] : []
        content {
          name  = "JOBVM_WORKER_POOLS"
          value = env.value
        }
      }
      dynamic "env" {
        # controller_extra_env: the settings without a Terraform variable.
        # The postcondition below refuses a name that the module sets.
        for_each = var.controller_extra_env
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "volume_mounts" {
        # The token hash of each worker pool, read on each use (cached 30 s).
        for_each = { for p in var.worker_pools : p.name => p }
        content {
          name       = "worker-pool-${volume_mounts.key}"
          mount_path = "${local.worker_pool_mount}/${volume_mounts.key}"
        }
      }
    }
    dynamic "volumes" {
      for_each = { for p in var.worker_pools : p.name => p }
      content {
        name = "worker-pool-${volumes.key}"
        secret {
          secret = volumes.value.token_secret
          items {
            version = "latest"
            path    = "token-sha256"
          }
        }
      }
    }
  }
  depends_on = [
    google_project_service.apis,
    time_sleep.iam_propagation,
    google_secret_manager_secret_iam_member.controller,
    google_secret_manager_secret_version.webhook,
    google_secret_manager_secret_version.github_app_empty,
    google_secret_manager_secret_version.setup_token,
    google_secret_manager_secret_version.console_token,
    google_secret_manager_secret_iam_member.console_token,
    google_secret_manager_secret_iam_member.controller_worker_pool,
    google_secret_manager_secret_iam_member.serverless_seal,
    google_secret_manager_secret_version.serverless_seal,
    google_secret_manager_secret_iam_member.controller_rotates_seal,
    google_secret_manager_secret_iam_member.gitlab,
  ]
  lifecycle {
    postcondition {
      # Each env name occurs one time. A second one comes from
      # controller_extra_env: the module sets that name already.
      condition     = length(distinct(self.template[0].containers[0].env[*].name)) == length(self.template[0].containers[0].env)
      error_message = "controller_extra_env sets a name that the module sets already on the ${each.value.name} service: ${join(", ", sort([for k in keys(var.controller_extra_env) : k if length([for e in self.template[0].containers[0].env : e if e.name == k]) > 1]))}. Use the Terraform variable of that setting."
    }
  }
}

moved {
  from = google_cloud_run_v2_service.controller
  to   = google_cloud_run_v2_service.run["controller"]
}

data "google_project" "this" {
  project_id = var.project_id
}

# --- Janitor schedule -------------------------------------------------------

resource "google_cloud_scheduler_job" "janitor" {
  project          = var.project_id
  name             = "${var.name}-janitor"
  region           = var.region
  schedule         = "*/10 * * * *"
  attempt_deadline = "300s"
  http_target {
    http_method = "POST"
    uri         = "${local.task_target_url}/tasks/janitor"
    oidc_token {
      service_account_email = google_service_account.controller.email
      audience              = local.controller_url
    }
  }
  # With tasks_service: the URL changes after the tasks service exists.
  depends_on = [google_project_service.apis, google_cloud_run_v2_service.run, google_cloud_run_v2_service_iam_member.tasks_invoker]
}

# The lost VM check: the runner registration of a job VM that stopped
# during its job goes away within about 1 min, not at the next janitor
# run (a stress test showed the delay). The controller finds the lost
# VMs with one Compute Engine list call per run.
resource "google_cloud_scheduler_job" "lost_vm" {
  count            = var.lost_vm_check_schedule != "" ? 1 : 0
  project          = var.project_id
  name             = "${var.name}-lost-vm"
  region           = var.region
  schedule         = var.lost_vm_check_schedule
  attempt_deadline = "60s"
  http_target {
    http_method = "POST"
    uri         = "${local.task_target_url}/tasks/lostvm"
    oidc_token {
      service_account_email = google_service_account.controller.email
      audience              = local.controller_url
    }
  }
  depends_on = [google_project_service.apis, google_cloud_run_v2_service.run, google_cloud_run_v2_service_iam_member.tasks_invoker]
}

# --- Artifacts bucket -------------------------------------------------------

# Binaries that the runner VMs download at boot (the cache server bundle).
# The runner identity can only read it, so a CI job cannot change what
# later VMs run. The controller also keeps its small shared state here
# (state/*.json: the spot flip rule), so the bucket exists also without
# the cache.
resource "google_storage_bucket" "artifacts" {
  project                     = var.project_id
  name                        = "${var.name}-artifacts-${var.project_id}-${random_id.bucket.hex}"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true
  depends_on                  = [google_project_service.apis, google_kms_crypto_key_iam_member.agents]

  # CMEK (cmek.tf): the default key of new objects.
  dynamic "encryption" {
    for_each = local.kms_key != "" ? [1] : []
    content {
      default_kms_key_name = local.kms_key
    }
  }

  # The item keys of the controller state (provider.ItemState): one
  # small object for each job end claim (state/items/jobend/), for each
  # pending record (state/items/pending/), for each index lane of the
  # pending records (state/items/pendingidx/), for the quota wait lanes
  # (state/items/quotawait/) and for each waiting task of the quota wake
  # (state/items/quotawake/), and the reads of the console pages
  # (state/items/console/). The controller does not read them after the
  # job ends, or after MaxAge (24 h). GCS deletes them 3 days after their
  # last write.
  lifecycle_rule {
    condition {
      age            = 3
      matches_prefix = ["state/items/"]
    }
    action {
      type = "Delete"
    }
  }

  # The re-run records (state/rerun/ENV/REPO/RUN/ATTEMPT, written by the
  # re-run task of the controller): one small object for each run
  # attempt with a preempted job. A record that is not done waits for the
  # end of all jobs of its run attempt. A GitHub workflow run lasts at
  # most 35 days (with the wait and the approval time), so a record can
  # stay with no write for up to 35 days and then get the next preempted
  # job. A redelivery of the completed webhook comes at most 3 days after
  # the first delivery, and the re-run task tries for about 1 h. 35 days
  # + 3 days + 1 day = 39 days. GCS deletes a record 45 days after its
  # last write. The janitor of the home-lab state store uses the same
  # keep time. A shorter rule can delete a record that is not done: the
  # re-run then loses the earlier jobs of the attempt. The key stays the
  # same, so a rollout needs no read of an old key.
  #
  # The same rule deletes the max-parallel slot records
  # (state/maxpar/ENV/RUN/HASH, one small object for each capped matrix
  # of a run). The launches and the webhooks of the jobs of the run read
  # a record. A run lasts at most 35 days, so the same 45 days are safe.
  # The prefix does not match state/maxpar-job/ (the job records are
  # item keys).
  lifecycle_rule {
    condition {
      age            = 45
      matches_prefix = ["state/rerun/", "state/maxpar/"]
    }
    action {
      type = "Delete"
    }
  }

  # The usage meter claims (state/claims/usage/): one small object for
  # each counted job. A job on a self-hosted runner can run for 5 days,
  # and its cleanup counts it again (a duplicate that the claim finds).
  # GCS deletes the claims 40 days after their last write. The month
  # counts (state/usage/) stay.
  lifecycle_rule {
    condition {
      age            = 40
      matches_prefix = ["state/claims/"]
    }
    action {
      type = "Delete"
    }
  }

  lifecycle {
    # A bucket name without dots has 63 characters at most. jobvm init
    # checks the same rule.
    precondition {
      condition     = length(var.name) + length(var.project_id) <= 45
      error_message = "name and project_id have more than 45 characters together: the bucket name <name>-artifacts-<project_id>-<6 hex> has 63 characters at most. Use a shorter name."
    }
  }
}

moved {
  from = google_storage_bucket.artifacts[0]
  to   = google_storage_bucket.artifacts
}

# The controller reads and writes only the objects under state/.
resource "google_storage_bucket_iam_member" "controller_state" {
  bucket = google_storage_bucket.artifacts.name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title      = "jobvm-state-only"
    expression = "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.artifacts.name}/objects/state/\")"
  }
}

resource "google_storage_bucket_iam_member" "runner_artifacts" {
  # jobvm-otelcol: the VMs also download the collector bundle (otelcol.tf).
  count  = var.enable_cache || local.otelcol_on ? 1 : 0
  bucket = google_storage_bucket.artifacts.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.runner.email}"
  # Threat model: the VMs read only the cache and collector bundles. Job code in
  # standard isolation has the token of this account, so it must not read
  # the controller state under state/.
  condition {
    title      = "jobvm-bundles-only"
    expression = local.bundles_condition
  }
  lifecycle {
    # The new conditional binding comes first, so the VMs keep their read.
    create_before_destroy = true
  }
}

# --- Billing export dataset -------------------------------------------------

# The dataset for the Cloud Billing export (https://jobvm.dev/docs/cost-reporting). The
# export itself is a setting of the billing account: Billing > Billing
# export > BigQuery export > Detailed usage cost. Terraform cannot turn it
# on. "jobvm doctor" (check gcp.billing-export) tells if it is on, and
# "jobvm cost --billing-table" reads it.
resource "google_bigquery_dataset" "billing" {
  count                      = var.billing_export_dataset != "" ? 1 : 0
  project                    = var.project_id
  dataset_id                 = var.billing_export_dataset
  location                   = var.billing_export_location
  description                = "Cloud Billing export for JobVM cost reports"
  delete_contents_on_destroy = false
  depends_on                 = [google_project_service.apis]
}
