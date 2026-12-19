# The tasks service (opt-in): a second Cloud Run service of the controller
# image that serves only /tasks/*.
#
# Problem: one controller instance has 40 request slots, and a launch
# task holds one slot until its VM insert ends (8 to 18 s, measured on
# dev). In a burst, the launch tasks hold all slots, and the webhooks
# wait longer than the 10 s limit of GitHub (scalebench: 19.2 s p50 for
# 500 webhooks in 10 s on one instance).
#
# With tasks_service = true:
#   - The service ${var.name}-tasks has the same container template as
#     the controller service (main.tf, google_cloud_run_v2_service.run),
#     plus JOBVM_ROLE=tasks. It refuses all paths except /tasks/*,
#     /status and /version.
#   - The controller and the listener send the tasks to it
#     (JOBVM_TASKS_URL). The Cloud Scheduler jobs (janitor, lost VM
#     check, canary) call it.
#   - Cloud Run checks the OIDC token of each request: only the
#     controller service account (the account of the Cloud Tasks and
#     Cloud Scheduler tokens) has roles/run.invoker. The controller also
#     checks the token, as before. The OIDC audience stays the controller
#     URL (custom_audiences).
#   - The controller service keeps the webhooks, the console, the setup
#     pages, the cache and the VM endpoints. It still serves /tasks/*, so
#     a task with the old URL works during the change.
#   - The open dispatches of the launch queues go from 100 to
#     tasks_service_dispatches.
#
# Turn it on when no burst runs: for about one minute of the apply, a
# task can go to the tasks service before it exists. Cloud Tasks then
# retries it (5 s, then longer).
#
# Rollback: tasks_service = false. The tasks go to the controller service
# again.

variable "tasks_service" {
  description = "Run the Cloud Tasks requests (/tasks/*) in a second Cloud Run service, NAME-tasks, of the same image. The webhooks then never wait for a request slot that a launch task holds. The tasks service accepts only requests with a token of the controller service account (IAM check of Cloud Run). Cost: about one more instance while tasks run (request-based billing, no minimum instance)."
  type        = bool
  default     = false
}

variable "tasks_service_concurrency" {
  description = "The requests in one instance of the tasks service (max_instance_request_concurrency). A launch task holds one request until its VM insert ends (about 10 s). Only with tasks_service."
  type        = number
  default     = 40
  validation {
    condition     = var.tasks_service_concurrency >= 1 && var.tasks_service_concurrency <= 1000 && floor(var.tasks_service_concurrency) == var.tasks_service_concurrency
    error_message = "tasks_service_concurrency must be a whole number from 1 to 1000."
  }
}

variable "tasks_service_max_instances" {
  description = "The maximum instances of the tasks service. tasks_service_concurrency x tasks_service_max_instances must be at least tasks_service_dispatches, and should be at least tasks_service_dispatches x 1.25 (the completion queues add a quarter). Only with tasks_service."
  type        = number
  default     = 13
  validation {
    condition     = var.tasks_service_max_instances >= 1 && var.tasks_service_max_instances <= 1000 && floor(var.tasks_service_max_instances) == var.tasks_service_max_instances
    error_message = "tasks_service_max_instances must be a whole number from 1 to 1000."
  }
}

variable "tasks_service_timeout" {
  description = "The request timeout of the tasks service, in seconds. It must be longer than the insert wait (3 min) and the hedge of a launch task, and longer than the cleanup of a spot VM after a preemption notice. That cleanup takes up to about 550 s: the last guest facts (up to 37 s), a hold of up to 270 s after the notice plus a last check (30 s), the delete (30 s), the hedge VM and one more record check 60 s after the delete (30 s), the re-run (90 s) and the job end records (30 s). The minimum 570 adds a margin for the calls before the hold. The controller waits for the record check after the delete only until 420 s after the start of the cleanup (default), so the check, the re-run and the job end records end within 570 s. Only with tasks_service."
  type        = number
  default     = 600
  validation {
    condition     = var.tasks_service_timeout >= 570 && var.tasks_service_timeout <= 3600 && floor(var.tasks_service_timeout) == var.tasks_service_timeout
    error_message = "tasks_service_timeout must be a whole number of seconds from 570 to 3600."
  }
}

variable "tasks_service_dispatches" {
  description = "The open dispatches of the launch task queues together when tasks_service is on (without it: 100). The completion queues add a quarter of this value. One launch holds one dispatch for about 11 s, so 400 gives about 2,000 launches per minute in a burst, if the Compute Engine API quotas of the project allow it. Only with tasks_service."
  type        = number
  default     = 400
  validation {
    condition     = var.tasks_service_dispatches >= 1 && var.tasks_service_dispatches <= 5000 && floor(var.tasks_service_dispatches) == var.tasks_service_dispatches
    error_message = "tasks_service_dispatches must be a whole number from 1 to 5000."
  }
}

variable "tasks_service_ingress" {
  description = "The ingress of the tasks service: \"internal\" (default; Cloud Tasks and Cloud Scheduler of the same project count as internal sources, as the Cloud Run documentation says) or \"all\" (the IAM check of Cloud Run still refuses requests without a token of the controller service account). Only with tasks_service."
  type        = string
  default     = "internal"
  validation {
    condition     = contains(["internal", "all"], var.tasks_service_ingress)
    error_message = "tasks_service_ingress must be \"internal\" or \"all\"."
  }
}

locals {
  # The deterministic Cloud Run URLs: https://NAME-PROJECTNUMBER.REGION.run.app.
  # local.controller_url is in spend.tf.
  tasks_url = "https://${var.name}-tasks-${data.google_project.this.number}.${var.region}.run.app"
  # The URL of the task requests and of the Cloud Scheduler jobs.
  task_target_url = var.tasks_service ? local.tasks_url : local.controller_url
  # The open dispatches of the launch queues (main.tf, tasks_queue_concurrent).
  # The completion queues add a quarter (main.tf, tasks_completion_dispatches).
  tasks_dispatches = var.tasks_service ? var.tasks_service_dispatches : 100

  # The Cloud Run services of main.tf (google_cloud_run_v2_service.run).
  run_services = { for k, v in {
    controller = {
      name          = "${var.name}-controller"
      ingress       = "INGRESS_TRAFFIC_ALL"
      iam_invoker   = false
      iap           = false
      audiences     = null
      timeout       = "600s"
      concurrency   = 40
      max_instances = 10
    }
    tasks = {
      name          = "${var.name}-tasks"
      ingress       = var.tasks_service_ingress == "internal" ? "INGRESS_TRAFFIC_INTERNAL_ONLY" : "INGRESS_TRAFFIC_ALL"
      iam_invoker   = true
      iap           = false
      audiences     = [local.controller_url]
      timeout       = "${var.tasks_service_timeout}s"
      concurrency   = var.tasks_service_concurrency
      max_instances = var.tasks_service_max_instances
    }
    console = {
      name          = "${var.name}-console"
      ingress       = "INGRESS_TRAFFIC_ALL"
      iam_invoker   = true
      iap           = true
      audiences     = null
      timeout       = "600s"
      concurrency   = 40
      max_instances = 10
    }
  } : k => v if k == "controller" || (k == "tasks" && var.tasks_service) || (k == "console" && local.console_iap) }
}

# Only the controller service account calls the tasks service: Cloud
# Tasks and Cloud Scheduler sign their OIDC tokens as this account.
resource "google_cloud_run_v2_service_iam_member" "tasks_invoker" {
  count    = var.tasks_service ? 1 : 0
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.run["tasks"].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.controller.email}"
  lifecycle {
    precondition {
      condition     = var.tasks_service_concurrency * var.tasks_service_max_instances >= var.tasks_service_dispatches
      error_message = "tasks_service_concurrency x tasks_service_max_instances is less than tasks_service_dispatches: Cloud Run then refuses the extra tasks (HTTP 429), and Cloud Tasks retries them later. Raise the instances or lower the dispatches."
    }
  }
}

# The completion queues (main.tf) add a quarter of the dispatch limit.
# With fewer request slots, Cloud Run can refuse a completion task (HTTP
# 429) in a burst, and Cloud Tasks then slows the completion queue. This
# is a warning only: an older install with exactly enough slots for the
# launch queues still applies. The sums use the dispatches of the queues
# after the round up for the shards: 400 over 3 launch queues is 3 x 134,
# 402 in all (review 2026-11-28 afternoon, finding 20).
check "tasks_service_completion_slots" {
  assert {
    condition     = !var.tasks_service || var.tasks_service_concurrency * var.tasks_service_max_instances >= local.tasks_queue_concurrent * var.tasks_queue_shards + local.tasks_completion_concurrent * var.tasks_completion_queue_shards
    error_message = "tasks_service_concurrency x tasks_service_max_instances is less than tasks_service_dispatches plus the completion queue dispatches (a quarter more). Raise tasks_service_max_instances."
  }
}

output "tasks_service_url" {
  description = "The URL of the tasks service (tasks_service), or null."
  value       = var.tasks_service ? google_cloud_run_v2_service.run["tasks"].uri : null
}
