# --- Serverless runners on Cloud Run ---------------------------------------
# Prototype. A job with the label runtime=serverless runs in Cloud Run
# instead of a VM. Two modes (serverless_mode):
#
# - "service" (the default): one Cloud Run service for each image and
#   shape, with
#   request-based billing (no 1-minute minimum), concurrency 1 and min
#   instances 0. The controller makes one Cloud Tasks HTTP task for each
#   job. Cloud Tasks sends the sealed JIT config to the service and keeps
#   the request open while the job runs. Limit: 30 minutes for each job
#   (the largest Cloud Tasks dispatch deadline).
# - "job": one Cloud Run job for each image and shape. The controller
#   starts an
#   execution with the JIT config and the runner name as environment
#   overrides. Cloud Run bills each task for 1 minute at least.
#
# Cloud Run sets the image, CPU and memory per service or job, and a
# request or an execution cannot change them. Thus the module makes one
# for each image (serverless_images) and shape (serverless_shapes).
#
# Names: the image "base" keeps the name NAME-sl-SHAPE and the for_each
# key SHAPE of the installs before serverless_images. Another image gets
# NAME-sl-IMAGE-SHAPE and the key IMAGE/SHAPE. Cloud Run allows 49
# characters in a service name; a precondition checks it.
#
# Security:
# - The tasks run as the service account NAME-serverless. It has no roles.
#   It is not the controller account and not the runner VM account.
# - The controller gets roles/run.jobsExecutorWithOverrides and
#   roles/run.viewer on these jobs only, not on the project.
# - Cloud Run keeps the overrides of an execution in the execution
#   resource and in the System Event audit log (400 days; measured
#   2026-11-22). Thus the controller seals the JIT config with the key
#   NAME-serverless-seal-key (AES-256-CBC and HMAC-SHA256). The tasks read
#   the key from Secret Manager at the task start.

variable "serverless_runners" {
  description = "Run jobs with the label runtime=serverless on Cloud Run instead of VMs (serverless_mode). Needs serverless_images (or the deprecated serverless_image). Off: such a job fails with a label error."
  type        = bool
  default     = false
}

variable "serverless_mode" {
  description = "How serverless runners run. \"service\": a Cloud Run service with request-based billing and one request for each job. A job then has 30 minutes at most. \"job\": a Cloud Run job execution for each job. Google bills each execution for 1 minute at least."
  type        = string
  default     = "service"
  validation {
    condition     = contains(["service", "job"], var.serverless_mode)
    error_message = "serverless_mode must be \"service\" or \"job\"."
  }
}

variable "serverless_min_instances" {
  description = "Service mode: the warm instances of each Cloud Run service (min instances). Cloud Run starts new instances at a limited rate. In a burst of 30 jobs (2026-11-23), 19 jobs started at once. The next requests got HTTP 429 for about 15 s. Warm instances remove that wait for the first N jobs of a burst. Google bills each warm instance while it is idle, at the idle rate with CPU throttling. Each job still gets a fresh instance, because the runner exits after its job. 0: no warm instances."
  type        = number
  default     = 0
  validation {
    condition     = var.serverless_min_instances >= 0 && var.serverless_min_instances <= var.serverless_max_instances
    error_message = "serverless_min_instances must be 0 to serverless_max_instances."
  }
}

variable "serverless_max_instances" {
  description = "Service mode: the largest number of serverless jobs that run at the same time for each image and shape. This is the max instances of each Cloud Run service, at the service level and in the revision template. Each job needs a new instance. Thus a burst of N jobs needs about N / max instances rounds of (job time + about 20 s). An idle instance costs nothing (min instances 0). The Cloud Run CPU and memory quota of the region also limits the jobs. The queue of the serverless tasks dispatches at most the sum over the services."
  type        = number
  default     = 50
  validation {
    condition     = var.serverless_max_instances >= 1 && var.serverless_max_instances <= 1000
    error_message = "serverless_max_instances must be 1 to 1000."
  }
}

variable "serverless_prescale" {
  description = "Service mode, preview: the controller raises the service-level min instances of a serverless Cloud Run service in a burst, and sets it back to 0 after the burst. In a cold burst of 100 jobs on a test install, Cloud Run started about 11 instances, then no instance for about 33 s, and the waiting requests got HTTP 500. A shape with 10 or more open jobs gets a floor of the open jobs, rounded up to 10, at most the max instances. The janitor (each 10 min) sets the floor back, so warm instances can stay up to about 10 min after a burst. Each warm instance costs money while idle. The effect on the job start time is not measured yet. true: the controller gets get and update permissions on the serverless services only (a custom role; the person who applies needs roles/iam.roleAdmin). false: the controller never changes a service. Before a change to false, wait until the gcp.serverless-scaling check of jobvm doctor shows no service-level minimum."
  type        = bool
  default     = false
}

variable "serverless_seal_rotation" {
  description = "The controller adds a new seal key to the secret NAME-serverless-seal-key each 24 h, and destroys the versions older than the previous one. The seal key opens the JIT config of each serverless job, and job code on a serverless runner can read the secret. With the rotation, a copied key opens new jobs for at most about 2 days. The secret holds 3 keys: the next, the current and the previous key. A queued job and a warm instance up to 24 h old keep working during a rotation. Opt-in for now. A Cloud Run test with the base image passed (2026-12-01): a ring of 2 keys opened a v2 value in a gen2 job, a gen2 service and a gen1 service, one key opened a v1 value, and an unknown key ID failed closed. Not tested: the rotation by the janitor, a real GitHub job through the module, and the node and python images. Before true, rebuild the serverless images from this version or later: an older image accepts only one key and only the format v1. true: the controller gets roles/secretmanager.secretVersionManager on that secret only, and seals in the format v2 with a key ID. false (the default): the key does not change, the controller seals in the format v1 with one key as before, and the module makes no extra role and no extra controller env value."
  type        = bool
  default     = false
}

variable "serverless_block_metadata" {
  description = "Block the metadata server for the job in the serverless containers. The container starts as root, adds an iptables rule that rejects each connection of the user runner to 169.254.169.254, and then drops to runner (no capabilities, no_new_privs) before the runner starts. Job code then cannot get a token of NAME-serverless, so it cannot read the seal key. When the rule cannot be added, the container exits and the job fails (fail closed). The job loses each use of the metadata server: Application Default Credentials from the metadata server, the project ID and the instance facts. The account NAME-serverless has no role other than the seal key, so a job had no other use of the token. GitHub OIDC with Workload Identity Federation does not use the metadata server and keeps working. Opt-in for now. A Cloud Run test with the base image passed (2026-12-01) in a gen2 job, a gen2 service and a gen1 service: runner could not reach the metadata server or remove the rule. Not tested: a real GitHub job through the module, and the node and python images. Before true, rebuild the serverless images from this version or later: an older image runs as runner, cannot add the rule and ignores the setting. false (the default): no rule; the container also starts as root and drops to runner."
  type        = bool
  default     = false
}

variable "serverless_queue_shards" {
  description = "Service mode: the number of Cloud Tasks queues that the controller uses for the serverless tasks. Cloud Tasks slows one queue down after 503 answers and for a sudden spike of tasks, and each queue ramps up by itself. In bursts of 100 jobs on a test install (n=2 for each value), the p95 from the job creation to the job start was 74 s with 16 queues and 106 to 158 s with 4 queues. The controller spreads the runners over the queues with a hash of the runner name. The module always makes 16 queues (the maximum), so a lower value deletes no queue. Queues cost nothing when idle. A change moves runners to other queues, so change it when no serverless job waits."
  type        = number
  default     = 16
  validation {
    condition     = var.serverless_queue_shards >= 1 && var.serverless_queue_shards <= 16 && floor(var.serverless_queue_shards) == var.serverless_queue_shards
    error_message = "serverless_queue_shards must be a whole number from 1 to 16."
  }
}

variable "serverless_queue_name_suffix" {
  description = "Service mode: an extra part of the names of the serverless queues. Empty (the default): the names are NAME-sl-HEX and NAME-sl-HEX-1 to NAME-sl-HEX-15 (HEX: 6 random hex digits of the install). A value such as b gives new names: NAME-sl-HEX-b and NAME-sl-HEX-b-1 to NAME-sl-HEX-b-15. Cloud Tasks blocks the name of a deleted queue for up to 3 days, so Terraform cannot make a queue again with that name in this time. Use a new value only when an apply fails for this reason, for example after serverless_runners was false and is true again. A change replaces all serverless queues: Cloud Tasks deletes the tasks in the old queues, so change it when no serverless job runs or waits."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^([a-z][a-z0-9]{0,7})?$", var.serverless_queue_name_suffix))
    error_message = "serverless_queue_name_suffix must be empty, or 1 to 8 lowercase letters and digits that start with a letter."
  }
}

variable "serverless_dispatch_rate" {
  description = "Service mode: the largest number of serverless requests per second of all serverless queues together. Each queue gets an equal part. Cloud Run starts new instances at a limited rate. In a burst of 100 jobs (a burst test on a test install), Cloud Run answered 89 requests in the first 60 s with HTTP 500 (no instance in time), and the queues then sent fewer requests. A limit near the instance start rate can prevent these answers. The best value is not measured. 0: no limit of the module (50 per second for each queue)."
  type        = number
  default     = 0
  validation {
    condition     = var.serverless_dispatch_rate >= 0 && var.serverless_dispatch_rate <= 500
    error_message = "serverless_dispatch_rate must be 0 to 500."
  }
}

variable "serverless_queue_log_ratio" {
  description = "Service mode: the part of the Cloud Tasks operations of the serverless queues that goes to Cloud Logging, from 0 to 1 (1: all). Each dispatch attempt then has a log entry with the queue, the task name, the response status and the times. Use it to measure the dispatch of each queue in a burst. The task body has the JIT config only in sealed form. Cloud Logging bills the volume above its free tier. 0: no queue logs."
  type        = number
  default     = 0
  validation {
    condition     = var.serverless_queue_log_ratio >= 0 && var.serverless_queue_log_ratio <= 1
    error_message = "serverless_queue_log_ratio must be 0 to 1."
  }
}

variable "serverless_retry_min_backoff" {
  description = "Service mode: the first wait of Cloud Tasks before it tries a serverless task again. Examples are a 503 from an instance that exits after its job, or a 429 at max instances. A duration such as \"1s\"."
  type        = string
  default     = "1s"
  validation {
    condition     = can(regex("^[0-9]+(\\.[0-9]+)?s$", var.serverless_retry_min_backoff))
    error_message = "serverless_retry_min_backoff must be a duration in seconds, such as \"1s\" or \"0.5s\"."
  }
}

variable "serverless_retry_max_backoff" {
  description = "Service mode: the longest wait of Cloud Tasks between two tries of a serverless task. The default is the same as serverless_retry_min_backoff: the wait does not grow during a burst. Set a larger value (for example \"10s\") when many tasks wait at max instances for a long time."
  type        = string
  default     = "1s"
  validation {
    condition     = can(regex("^[0-9]+(\\.[0-9]+)?s$", var.serverless_retry_max_backoff))
    error_message = "serverless_retry_max_backoff must be a duration in seconds, such as \"1s\" or \"10s\"."
  }
}

variable "serverless_images" {
  description = "The container images of the serverless runners (the JobVM Cloud Run runner images). The map is image name => image reference, for example { base = \"REGION-docker.pkg.dev/PROJECT/jobvm/cloudrun-base:2.338.2\", node = \"...cloudrun-node:2.338.2\" }. The label image=NAME selects one image. A job without image= gets \"base\". Each image gets one Cloud Run service (or job) for each shape. A name starts with a lower case letter, then has at most 11 lower case letters or digits. Use a digest or a fixed tag."
  type        = map(string)
  default     = {}
  validation {
    condition     = alltrue([for k, v in var.serverless_images : can(regex("^[a-z][a-z0-9]{0,11}$", k)) && v != ""])
    error_message = "Each serverless_images key must be a lower case letter, then at most 11 lower case letters or digits (no \"-\"), and each value an image reference."
  }
}

variable "serverless_image" {
  description = "Deprecated: use serverless_images. The image \"base\" of the serverless runners. A serverless_images entry \"base\" wins over it."
  type        = string
  default     = ""
}

variable "serverless_shapes" {
  description = "The sizes of the serverless runners: one Cloud Run service (or job) for each entry. Key: the shape name; cpu: 1, 2, 4, 6 or 8; memory_gb: in the Cloud Run range of that vCPU count. A job gets the smallest shape that fits its cpu= and ram= keys; the default cpu is 1."
  type = map(object({
    cpu       = number
    memory_gb = number
  }))
  default = { "1cpu" = { cpu = 1, memory_gb = 2 }, "2cpu" = { cpu = 2, memory_gb = 4 } }
  validation {
    condition     = alltrue([for k, s in var.serverless_shapes : can(regex("^[a-z0-9][a-z0-9-]{0,19}$", k)) && contains([1, 2, 4, 6, 8], s.cpu)])
    error_message = "Each serverless_shapes key must be 1 to 20 of [a-z0-9-], and cpu must be 1, 2, 4, 6 or 8."
  }
}

variable "serverless_vpc_egress" {
  description = "Send all traffic of the serverless runners through the runner subnet (Direct VPC egress, all traffic, network tag jobvm-serverless). Use it with egress nat or self_nat for fixed egress IPs. Each task uses one subnet IP while it runs and 7 minutes after. False: the Cloud Run default internet egress (Google IPs, not fixed)."
  type        = bool
  default     = false
}

variable "serverless_execution_environment" {
  description = "Service mode: the Cloud Run execution environment of the serverless services. \"gen2\" (the default): a microVM with full Linux compatibility. \"gen1\": the gVisor sandbox. Google says that gen1 has faster cold starts and suits bursty traffic. The effect on a burst of JobVM jobs is not measured. gen1 can break a job: gVisor emulates most, but not all, system calls (for example, no perf_event_open, userfaultfd or fanotify, and io_uring only in part). gen1 also has no Linux cgroup functionality and no NFS, and its CPU and network are slower. gen1 is a different isolation boundary (a sandbox, not a microVM). Cloud Run jobs (serverless_mode job) always use gen2. A change makes a new revision of each serverless service."
  type        = string
  default     = "gen2"
  validation {
    condition     = contains(["gen1", "gen2"], var.serverless_execution_environment)
    error_message = "serverless_execution_environment must be \"gen1\" or \"gen2\"."
  }
}

locals {
  serverless         = var.serverless_runners
  serverless_service = local.serverless && var.serverless_mode == "service"
  # The dispatch rate of each serverless queue (serverless_dispatch_rate).
  serverless_queue_rate = var.serverless_dispatch_rate > 0 ? var.serverless_dispatch_rate / var.serverless_queue_shards : 50
  # The module always makes this number of serverless queues (the
  # largest serverless_queue_shards). The controller uses the first
  # serverless_queue_shards of them. Thus a lower value deletes no
  # queue: Cloud Tasks blocks the name of a deleted queue for up to 3
  # days, and a later higher value could not make the queue again.
  serverless_queue_max = 16
  # The first part of the serverless queue names
  # (serverless_queue_name_suffix).
  serverless_queue_base = var.serverless_queue_name_suffix == "" ? "${var.name}-sl-${random_id.bucket.hex}" : "${var.name}-sl-${random_id.bucket.hex}-${var.serverless_queue_name_suffix}"
  serverless_job        = local.serverless && var.serverless_mode == "job"
  # The image names and references; the deprecated serverless_image is
  # the image "base".
  serverless_images = merge(var.serverless_image != "" ? { base = var.serverless_image } : {}, var.serverless_images)
  # One Cloud Run service (or job) for each image and shape. The key and
  # the name of the image "base" are the same as before serverless_images,
  # so an old install keeps its services.
  serverless_units = {
    for p in setproduct(sort(keys(local.serverless_images)), sort(keys(var.serverless_shapes))) :
    (p[0] == "base" ? p[1] : "${p[0]}/${p[1]}") => {
      image_name = p[0]
      image      = local.serverless_images[p[0]]
      shape      = p[1]
      cpu        = var.serverless_shapes[p[1]].cpu
      memory_gb  = var.serverless_shapes[p[1]].memory_gb
      name       = p[0] == "base" ? "${var.name}-sl-${p[1]}" : "${var.name}-sl-${p[0]}-${p[1]}"
    }
  }
  serverless_names_ok = alltrue([for u in local.serverless_units : length(u.name) <= 49]) && length(distinct([for u in local.serverless_units : u.name])) == length(local.serverless_units)
  serverless_shapes_env = local.serverless ? jsonencode([
    for k, u in local.serverless_units : {
      name      = u.shape
      image     = u.image_name
      target    = local.serverless_service ? google_cloud_run_v2_service.serverless[k].id : google_cloud_run_v2_job.serverless[k].id
      url       = local.serverless_service ? google_cloud_run_v2_service.serverless[k].uri : ""
      cpu       = u.cpu
      memory_gb = u.memory_gb
    }
  ]) : ""
}

resource "google_service_account" "serverless" {
  count        = local.serverless ? 1 : 0
  project      = var.project_id
  account_id   = "${var.name}-serverless"
  display_name = "JobVM serverless runners (Cloud Run jobs)"
}

# The seal key of the JIT configs: 64 random bytes in hex. It is in the
# Terraform state, as the webhook secret is. With serverless_seal_rotation
# (opt-in), this is only the first key: the controller adds a version
# with a key ring (3 keys in hex, separated by commas) each 24 h. The Cloud Run
# resources read "latest" at the instance start. The controller never
# destroys the version of Terraform (JOBVM_SERVERLESS_SEAL_KEEP_VERSION);
# its key leaves the ring after 2 rotations and then opens no job.
resource "random_id" "serverless_seal" {
  count       = local.serverless ? 1 : 0
  byte_length = 64
}

resource "google_secret_manager_secret" "serverless_seal" {
  count     = local.serverless ? 1 : 0
  project   = var.project_id
  secret_id = "${var.name}-serverless-seal-key"
  replication {
    auto {}
  }
  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "serverless_seal" {
  count       = local.serverless ? 1 : 0
  secret      = google_secret_manager_secret.serverless_seal[0].id
  secret_data = random_id.serverless_seal[0].hex
}

# The controller seals; the serverless tasks open.
resource "google_secret_manager_secret_iam_member" "serverless_seal" {
  for_each  = local.serverless ? toset(["controller", "serverless"]) : toset([])
  project   = var.project_id
  secret_id = google_secret_manager_secret.serverless_seal[0].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${each.key == "controller" ? google_service_account.controller.email : google_service_account.serverless[0].email}"
}

# The seal key rotation (serverless_seal_rotation): the controller adds,
# lists and destroys the versions of this secret only. The role has no
# access to a value; secretAccessor above gives the read.
resource "google_secret_manager_secret_iam_member" "controller_rotates_seal" {
  count     = local.serverless && var.serverless_seal_rotation ? 1 : 0
  project   = var.project_id
  secret_id = google_secret_manager_secret.serverless_seal[0].secret_id
  role      = "roles/secretmanager.secretVersionManager"
  member    = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_cloud_run_v2_job" "serverless" {
  for_each            = local.serverless_job ? local.serverless_units : {}
  project             = var.project_id
  name                = each.value.name
  location            = var.region
  deletion_protection = false
  labels              = { jobvm = "serverless", jobvm-install = lower(var.name), jobvm-image = each.value.image_name }

  lifecycle {
    precondition {
      condition     = length(local.serverless_images) > 0
      error_message = "serverless_runners needs serverless_images (the Cloud Run runner images)."
    }
    precondition {
      condition     = local.serverless_names_ok
      error_message = "The Cloud Run names NAME-sl-IMAGE-SHAPE must be unique and 49 characters or fewer: use shorter serverless_images or serverless_shapes keys."
    }
    precondition {
      condition     = !var.serverless_vpc_egress || !contains(["proxy", "managed_proxy"], local.egress)
      error_message = "serverless_vpc_egress does not support egress proxy or managed_proxy yet: the runner image has no proxy settings. Without serverless_vpc_egress, the serverless runners use the Cloud Run internet egress and need no proxy."
    }
  }

  template {
    task_count  = 1
    parallelism = 1
    template {
      service_account       = google_service_account.serverless[0].email
      max_retries           = 0
      timeout               = "3600s" # each execution sets its own timeout (labels max-hours)
      execution_environment = "EXECUTION_ENVIRONMENT_GEN2"
      containers {
        image = each.value.image
        env {
          name = "JOBVM_SEAL_KEY"
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.serverless_seal[0].secret_id
              version = "latest"
            }
          }
        }
        # serverless_block_metadata (the metadata block for the job user).
        dynamic "env" {
          for_each = var.serverless_block_metadata ? [1] : []
          content {
            name  = "JOBVM_BLOCK_METADATA"
            value = "1"
          }
        }
        resources {
          limits = {
            cpu    = tostring(each.value.cpu)
            memory = "${each.value.memory_gb * 1024}Mi"
          }
        }
      }
      dynamic "vpc_access" {
        for_each = var.serverless_vpc_egress ? [1] : []
        content {
          egress = "ALL_TRAFFIC"
          network_interfaces {
            subnetwork = local.subnetwork
            tags       = ["jobvm-serverless"]
          }
        }
      }
    }
  }
  depends_on = [
    google_project_service.apis,
    google_secret_manager_secret_iam_member.serverless_seal,
    google_secret_manager_secret_version.serverless_seal,
  ]
}

# Run executions with overrides (the JIT config). A role on the job does
# not allow cancel or get of an execution (measured 2026-11-22). The
# controller does not need them.
resource "google_cloud_run_v2_job_iam_member" "controller_runs_serverless" {
  for_each = google_cloud_run_v2_job.serverless
  project  = var.project_id
  location = var.region
  name     = each.value.name
  role     = "roles/run.jobsExecutorWithOverrides"
  member   = "serviceAccount:${google_service_account.controller.email}"
}

# List the executions of a job: a retried launch task finds the execution
# of its runner name and starts no second one.
resource "google_cloud_run_v2_job_iam_member" "controller_views_serverless" {
  for_each = google_cloud_run_v2_job.serverless
  project  = var.project_id
  location = var.region
  name     = each.value.name
  role     = "roles/run.viewer"
  member   = "serviceAccount:${google_service_account.controller.email}"
}

# --- Service mode -----------------------------------------------------------

# One service for each image and shape. Request-based billing (cpu_idle): Cloud Run
# bills the instance start, the request time and the shutdown, rounded up
# to 100 ms, with no minimum. The container has CPU only during a request,
# so the runner runs inside the request (cmd/jobvm-serverless). After the
# job, the process exits, and the next job gets a new instance.
resource "google_cloud_run_v2_service" "serverless" {
  for_each            = local.serverless_service ? local.serverless_units : {}
  project             = var.project_id
  name                = each.value.name
  location            = var.region
  deletion_protection = false
  labels              = { jobvm = "serverless", jobvm-install = lower(var.name), jobvm-image = each.value.image_name }
  # Only Google-internal sources (Cloud Tasks in this project) reach it,
  # and only with a token of the controller account (run.invoker below).
  ingress = "INGRESS_TRAFFIC_INTERNAL_ONLY"

  # The module does not set the service-level min_instance_count. The
  # field is optional and computed in the provider, so a value that the
  # pre-scale (serverless_prescale) sets gives no plan difference, and no
  # ignore_changes is necessary. An apply sends the value of the state
  # back; the janitor of the controller corrects a stale value.
  # serverless_min_instances is the template minimum; Cloud Run uses the
  # larger of the two minimums.
  #
  # The service-level maximum limits all revisions together. Without this
  # block, Cloud Run sets its own value, and the provider sends that value
  # back with each update (the block is "default from API"). A test
  # install had 20 for 1 vCPU and 10 for 2 vCPU next to a template maximum
  # of 50 (2026-11-29): at most 20 jobs at the same time in each burst.
  # The service-level field needs the google provider 7.0 or later.
  scaling {
    max_instance_count = var.serverless_max_instances
  }

  lifecycle {
    precondition {
      condition     = length(local.serverless_images) > 0
      error_message = "serverless_runners needs serverless_images (the Cloud Run runner images)."
    }
    precondition {
      condition     = local.serverless_names_ok
      error_message = "The Cloud Run names NAME-sl-IMAGE-SHAPE must be unique and 49 characters or fewer: use shorter serverless_images or serverless_shapes keys."
    }
    precondition {
      condition     = !var.serverless_vpc_egress || !contains(["proxy", "managed_proxy"], local.egress)
      error_message = "serverless_vpc_egress does not support egress proxy or managed_proxy yet: the runner image has no proxy settings. Without serverless_vpc_egress, the serverless runners use the Cloud Run internet egress and need no proxy."
    }
  }

  template {
    # serverless_execution_environment. Cloud Run jobs (above) are always gen2.
    service_account                  = google_service_account.serverless[0].email
    execution_environment            = var.serverless_execution_environment == "gen1" ? "EXECUTION_ENVIRONMENT_GEN1" : "EXECUTION_ENVIRONMENT_GEN2"
    max_instance_request_concurrency = 1
    # The Cloud Tasks dispatch deadline is 30 min at most; the request
    # timeout is a little longer, so that Cloud Tasks ends the request.
    timeout = "1860s"
    scaling {
      min_instance_count = var.serverless_min_instances
      max_instance_count = var.serverless_max_instances
    }
    containers {
      image   = each.value.image
      command = ["/opt/jobvm/jobvm-serverless"]
      env {
        name = "JOBVM_SEAL_KEY"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.serverless_seal[0].secret_id
            version = "latest"
          }
        }
      }
      # serverless_block_metadata (the metadata block for the job user).
      dynamic "env" {
        for_each = var.serverless_block_metadata ? [1] : []
        content {
          name  = "JOBVM_BLOCK_METADATA"
          value = "1"
        }
      }
      resources {
        limits = {
          cpu    = tostring(each.value.cpu)
          memory = "${each.value.memory_gb * 1024}Mi"
        }
        cpu_idle          = true # request-based billing
        startup_cpu_boost = true
      }
    }
    dynamic "vpc_access" {
      for_each = var.serverless_vpc_egress ? [1] : []
      content {
        egress = "ALL_TRAFFIC"
        network_interfaces {
          subnetwork = local.subnetwork
          tags       = ["jobvm-serverless"]
        }
      }
    }
  }
  depends_on = [
    google_project_service.apis,
    google_secret_manager_secret_iam_member.serverless_seal,
    google_secret_manager_secret_version.serverless_seal,
  ]
}

# The controller account is the only invoker. Cloud Tasks sends its OIDC
# token (the controller makes tokens for itself: controller_acts_as_self).
resource "google_cloud_run_v2_service_iam_member" "controller_invokes_serverless" {
  for_each = google_cloud_run_v2_service.serverless
  project  = var.project_id
  location = var.region
  name     = each.value.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.controller.email}"
}

# The pre-scale (serverless_prescale):
# the controller reads a serverless service and sets its service-level
# min instances. IAM cannot limit an update to one field, so the custom
# role has the update permission of the whole service, on these services
# only. The Google page "Configure minimum instances" (read 2026-11-30)
# lists roles/iam.serviceAccountUser on the service identity for the
# update: the controller sends the service back with its identity
# NAME-serverless. That account has no project roles. Whether a change of
# the service-level scaling only needs it is not measured.
resource "google_project_iam_custom_role" "controller_prescale" {
  count       = local.serverless_service && var.serverless_prescale ? 1 : 0
  project     = var.project_id
  role_id     = "${replace(var.name, "-", "_")}_controller_prescale"
  title       = "JobVM controller serverless pre-scale (${var.name})"
  description = "Read and update of the serverless Cloud Run services of install ${var.name}: the pre-scale sets the service-level min instances."
  permissions = ["run.services.get", "run.services.update"]
}

resource "google_cloud_run_v2_service_iam_member" "controller_prescales_serverless" {
  for_each = local.serverless_service && var.serverless_prescale ? google_cloud_run_v2_service.serverless : {}
  project  = var.project_id
  location = var.region
  name     = each.value.name
  role     = google_project_iam_custom_role.controller_prescale[0].name
  member   = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_service_account_iam_member" "controller_prescale_uses_serverless" {
  count              = local.serverless_service && var.serverless_prescale ? 1 : 0
  service_account_id = google_service_account.serverless[0].name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.controller.email}"
}

# The queues of the serverless jobs: one task is one job. Cloud Tasks
# holds the request open until the runner exits. A try again is for "no
# instance free" (429 from Cloud Run, at max instances) and for an
# instance that ran a job and exits (503 from Cloud Run: "connection to
# the instance had an error"; one job for each instance). A try of a used
# JIT config fails at once on GitHub, so it is cheap. The controller does
# not log the task body.
#
# A stress test on a test install (2026-11-22): 100
# jobs, max instances 50. Cloud Run started an instance in 0.25 s (p50)
# and the runner took the job 3.5 s later, but the one queue sent only
# about 1 request per second for 3.5 min: at most 20 jobs ran at the same
# time. Cloud Tasks slows a queue down after 503 answers (52 in the
# burst) and for a sudden spike (system throttling). Thus:
#
# - serverless_queue_shards queues (default 16). The controller picks
#   the queue of a runner with a hash of its name. The throttling is per
#   queue. In bursts of 100 jobs (2026-11-29, n=2 for each value), the
#   p95 from the job creation to the job start was 74 s with 16 queues
#   and 106 to 158 s with 4 queues.
# - The concurrent dispatches of a queue: the sum of the max instances
#   of all serverless services (M) over the queues in use (S), rounded
#   up. The queues in use together allow S x ceil(M / S): at least M, at
#   most M + S - 1, and at least S (each queue allows 1 or more). Thus a
#   small install allows more open requests than its instances: 6
#   instances over 16 queues allow 16 (1 for each queue). The extra
#   requests get HTTP 429 (no instance free) and Cloud Tasks retries
#   them after 1 s. The round up is on purpose: the hash of the runner
#   name does not give each queue the same number of runners, and a
#   round down (floor) would leave instances unused while a full queue
#   waits. The burst tests used the round up (6 services, M = 300, 19
#   for each of 16 queues, 304 in all). The limit is not per service: a
#   burst of one shape can have more open requests than its own max
#   instances, and these also get HTTP 429.
# - Always 16 queues (local.serverless_queue_max); the controller uses
#   the first serverless_queue_shards. A deleted queue name stays
#   blocked for up to 3 days ("tombstone window", Cloud Tasks
#   queues.delete reference). If a lower value deleted queues, a later
#   higher value would fail to create them, and the apply would stop.
#   An unused queue gets no task and costs nothing.
# - A short and constant retry interval (serverless_retry_min_backoff and
#   serverless_retry_max_backoff, 1 s): a 503 is a short state of one
#   instance, and a wait that grows makes the burst slower.
# - serverless_dispatch_rate (default 0: 50 per second for each queue):
#   an optional limit of all queues together. In a burst of 100 jobs
#   (2026-11-29), Cloud Run answered 89 requests with HTTP 500 in the
#   first 60 s, and the queues then sent 9 to 32 requests in each 30 s.
# - A window of 30 min (the largest dispatch deadline), so that a long
#   burst drops no task. Cloud Tasks stops the tries when both
#   max_attempts and max_retry_duration are reached.
#
# Queue 0 keeps the name of the installs with one queue.
resource "google_cloud_tasks_queue" "serverless" {
  count    = local.serverless_service ? local.serverless_queue_max : 0
  project  = var.project_id
  name     = count.index == 0 ? local.serverless_queue_base : "${local.serverless_queue_base}-${count.index}"
  location = var.region
  rate_limits {
    max_dispatches_per_second = local.serverless_queue_rate
    max_concurrent_dispatches = ceil(var.serverless_max_instances * length(local.serverless_units) / var.serverless_queue_shards)
  }
  retry_config {
    max_attempts       = 100
    max_retry_duration = "1800s"
    min_backoff        = var.serverless_retry_min_backoff
    max_backoff        = var.serverless_retry_max_backoff
    max_doublings      = 3
  }
  # The task logs (serverless_queue_log_ratio): one entry for each
  # dispatch attempt and each response. The default 0 has no block.
  dynamic "stackdriver_logging_config" {
    for_each = var.serverless_queue_log_ratio > 0 ? [1] : []
    content {
      sampling_ratio = var.serverless_queue_log_ratio
    }
  }
  depends_on = [google_project_service.apis]
}

# A retried launch finds the task of its runner (BASIC view: no body).
resource "google_cloud_tasks_queue_iam_member" "controller_views_serverless" {
  count    = local.serverless_service ? local.serverless_queue_max : 0
  project  = var.project_id
  location = var.region
  name     = google_cloud_tasks_queue.serverless[count.index].name
  role     = "roles/cloudtasks.viewer"
  member   = "serviceAccount:${google_service_account.controller.email}"
}
