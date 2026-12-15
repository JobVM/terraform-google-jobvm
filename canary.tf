# --- Canary jobs --------------------------------------------------------------
#
# A canary is a tiny GitHub Actions job that JobVM starts on a schedule, one
# for each label. It measures the full path: the GitHub dispatch, the
# webhook, the launch, the VM boot, the runner start and the job. See
# https://jobvm.dev/docs/observability, "Canary jobs".
#
# Design: Cloud Scheduler calls the controller (POST /tasks/canary, OIDC as
# for the janitor). The controller sends a workflow_dispatch event for the
# canary workflow in canary.repo with the GitHub App. The App has Actions
# (write) already (re-runs after a spot preemption), and the Scheduler jobs
# use the controller identity, like the janitor. So the canary needs no new
# GitHub permission and no new IAM role.
#
# The canary needs a repository in your organization with the canary
# workflow file (canary.workflow) on the default branch. GitHub can start
# a workflow only from a file in a repository.

variable "canary" {
  description = "Canary jobs: a tiny job on a schedule for each label. The controller sends it as a workflow_dispatch event to canary.workflow in canary.repo (owner/name). The GitHub App must have an installation on that repository. The controller records jobvm_canary_start_seconds and jobvm_canary_success. See https://jobvm.dev/docs/observability, \"Canary jobs\"."
  type = object({
    enabled  = optional(bool, false)
    schedule = optional(string, "*/15 * * * *")
    labels   = optional(list(string), ["jobvm/cpu=2/arch=arm64/spot=true"])
    repo     = optional(string, "")
    # The workflow file in repo. It must have a workflow_dispatch input "label",
    # and it should have the input "canary_id" (in the job name).
    workflow = optional(string, "jobvm-canary.yml")
    # The branch or tag to run; empty: the default branch of repo.
    ref = optional(string, "")
  })
  default = {}
  validation {
    condition     = !var.canary.enabled || can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.canary.repo))
    error_message = "canary.repo must be owner/name when canary.enabled is true."
  }
  validation {
    condition     = !var.canary.enabled || (length(var.canary.labels) > 0 && length(var.canary.labels) <= 10)
    error_message = "canary.labels must have 1 to 10 labels."
  }
  validation {
    condition     = length(split(" ", trimspace(var.canary.schedule))) == 5
    error_message = "canary.schedule must be a cron expression with 5 fields, for example */15 * * * *."
  }
}

locals {
  canary_on = var.canary.enabled
  # One Cloud Scheduler job for each label. The key is a short hash: a
  # label has characters that a job name cannot have.
  canary_jobs = local.canary_on ? { for l in distinct(var.canary.labels) : substr(sha1(l), 0, 8) => l } : {}
  # The controller env of this part (main.tf).
  canary_env = local.canary_on ? {
    JOBVM_CANARY = jsonencode({
      repo     = var.canary.repo
      workflow = var.canary.workflow
      ref      = var.canary.ref
      labels   = distinct(var.canary.labels)
      schedule = var.canary.schedule
    })
  } : {}
}

resource "google_cloud_scheduler_job" "canary" {
  for_each         = local.canary_jobs
  project          = var.project_id
  name             = "${var.name}-canary-${each.key}"
  description      = "JobVM canary: ${each.value}"
  region           = var.region
  schedule         = var.canary.schedule
  time_zone        = "Etc/UTC"
  attempt_deadline = "60s"
  # A missed canary is a signal, not an error to hide: no retry.
  retry_config {
    retry_count = 0
  }
  http_target {
    http_method = "POST"
    uri         = "${local.task_target_url}/tasks/canary"
    headers     = { "Content-Type" = "application/json" }
    body        = base64encode(jsonencode({ label = each.value }))
    oidc_token {
      service_account_email = google_service_account.controller.email
      audience              = local.controller_url
    }
  }
  lifecycle {
    precondition {
      condition     = length(var.allowed_owners) == 0 || contains([for o in var.allowed_owners : lower(o)], lower(split("/", var.canary.repo)[0]))
      error_message = "The owner of canary.repo must be in allowed_owners."
    }
  }
  depends_on = [google_project_service.apis, google_cloud_run_v2_service.run, google_cloud_run_v2_service_iam_member.tasks_invoker]
}
