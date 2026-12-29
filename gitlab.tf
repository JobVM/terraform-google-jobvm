# --- GitLab intake (preview) ---------------------------------------------------
#
# Preview, not tested on a real GitLab. The controller gets GitLab job events, reads the job
# tags and records the event gitlab.job. With launch = true (phase 4), it
# launches one VM for each waiting JobVM job (the task POST
# /tasks/gitlab-launch); the janitor deletes the VM after the job.
#
# On (gitlab not null):
# - the controller env JOBVM_GITLAB (url, projects, groups), and the
#   secrets JOBVM_GITLAB_TOKEN and JOBVM_GITLAB_WEBHOOK_SECRET;
# - the route POST /webhook/gitlab (only with webhook_secret_id);
# - the Cloud Scheduler job of the repair poll (POST /tasks/gitlab-poll,
#   OIDC as for the janitor);
# - the runner token store (phase 2): the controller makes one Secret
#   Manager secret NAME_gitlab-runner-HASH for each tag set runner
#   (jobvm setup gitlab, POST /tasks/gitlab-setup). The two custom roles
#   below give the controller only what the store needs.
#
# - the service account NAME-gitlab-runner of the GitLab VMs (below). It
#   has the rights that the agent needs and the GitLab cache rights. The
#   GitHub job VMs keep the runner service account, with no GitLab cache
#   rights (review 2026-11-28 afternoon, finding 8).
#
# This module does not create the values of token_secret_id and
# webhook_secret_id. Add a version to each secret yourself. The runner
# token secrets stay after terraform destroy. Off (null,
# the default): no change.

variable "gitlab" {
  description = "Preview: the GitLab intake. The controller records GitLab jobs with a JobVM tag (event gitlab.job). With launch = true, it launches one VM for each waiting job. Null: off."
  type = object({
    # The GitLab web URL: https://gitlab.com or a self-managed GitLab.
    url = optional(string, "https://gitlab.com")
    # The Secret Manager secret ID with the GitLab API token (a group or
    # project access token, scope read_api).
    token_secret_id = string
    # The Secret Manager secret ID with the webhook signing token
    # (whsec_..., GitLab 19.1 or later). Null: no webhook route; the
    # repair poll is the only intake.
    webhook_secret_id = optional(string)
    # The projects (group/name or numeric ID) and the groups (path) that
    # can send jobs. The repair poll reads the pending jobs of the projects.
    projects = optional(list(string), [])
    groups   = optional(list(string), [])
    # The schedule of the repair poll (cron, UTC).
    poll_schedule = optional(string, "*/5 * * * *")
    # The runners of the tag sets take jobs of unprotected branches too.
    # Default false: protected branches and tags only (design section 9.1).
    # True: only the projects of "projects" that have the GitLab setting
    # ci_allow_fork_pipelines_to_run_in_parent_project = false get a VM.
    unprotected_runners = optional(bool, false)
    # Launch a VM for each waiting JobVM job (design phase 4, preview).
    # Default false: the controller records the jobs and launches no VM.
    # The runner image must have gitlab-runner (JOBVM_GITLAB_RUNNER=1).
    launch = optional(bool, false)
    # The seconds that the runner on a VM waits for a job (10 to 3600).
    wait_timeout_s = optional(number, 120)
    # The GCS bucket of the GitLab cache ([runners.cache.gcs] on the VM).
    # The module does not make the bucket. It gives the GitLab runner
    # service account object rights on this bucket only, and signBlob on
    # itself (the runner signs the cache URLs). Null: no GitLab cache.
    cache_bucket = optional(string)
    # The runner janitor: off, plan (an event with the plan) or delete
    # (the plan, then the delete of the items of an earlier plan).
    prune = optional(string, "off")
    # The token age in days after which the maintain task gives a runner
    # a new token. Default 7: a stolen token works for a limited time
    # (a rule of the threat model). 0: no rotation on a
    # schedule (jobvm doctor then warns when launch is on).
    rotate_days = optional(number, 7)
    # The schedule of the maintain task (cron, UTC): the runner janitor
    # and the token rotation. The task runs only with prune or rotate_days.
    maintain_schedule = optional(string, "23 * * * *")
    # Retry a GitLab job after a spot preemption of its VM. The API token
    # then needs the scope api. Default false.
    spot_retry = optional(bool, false)
  })
  default = null
  validation {
    condition     = var.gitlab == null || can(regex("^https://[^/ ]+(/[^ ]*)?$", var.gitlab.url))
    error_message = "gitlab.url must be an https:// URL, for example https://gitlab.com."
  }
  validation {
    condition     = var.gitlab == null || try(length(concat(var.gitlab.projects, var.gitlab.groups)) > 0, false)
    error_message = "gitlab needs at least one project or group."
  }
  validation {
    condition     = var.gitlab == null || try(trimspace(var.gitlab.token_secret_id) != "", false)
    error_message = "gitlab.token_secret_id must name a Secret Manager secret."
  }
  validation {
    condition     = var.gitlab == null || try(var.gitlab.wait_timeout_s >= 10 && var.gitlab.wait_timeout_s <= 3600 && floor(var.gitlab.wait_timeout_s) == var.gitlab.wait_timeout_s, false)
    error_message = "gitlab.wait_timeout_s must be a whole number of seconds from 10 to 3600."
  }
  validation {
    condition     = var.gitlab == null || try(length(split(" ", trimspace(var.gitlab.poll_schedule))) == 5, false)
    error_message = "gitlab.poll_schedule must be a cron expression with 5 fields, for example */5 * * * *."
  }
  validation {
    condition     = var.gitlab == null || try(var.gitlab.cache_bucket == null || can(regex("^[a-z0-9][a-z0-9._-]{1,220}[a-z0-9]$", var.gitlab.cache_bucket)), false)
    error_message = "gitlab.cache_bucket must be a GCS bucket name (lower case letters, digits, ., _ and -)."
  }
  validation {
    condition     = var.gitlab == null || try(contains(["off", "plan", "delete"], var.gitlab.prune), false)
    error_message = "gitlab.prune must be off, plan or delete."
  }
  validation {
    condition     = var.gitlab == null || try(var.gitlab.rotate_days >= 0 && var.gitlab.rotate_days <= 3650 && floor(var.gitlab.rotate_days) == var.gitlab.rotate_days, false)
    error_message = "gitlab.rotate_days must be a whole number of days from 0 to 3650."
  }
  validation {
    condition     = var.gitlab == null || try(length(split(" ", trimspace(var.gitlab.maintain_schedule))) == 5, false)
    error_message = "gitlab.maintain_schedule must be a cron expression with 5 fields, for example 23 * * * *."
  }
}

locals {
  gitlab_on = var.gitlab != null
  # The controller env of this part (main.tf). The secrets are in
  # gitlab_secret_env.
  gitlab_env = local.gitlab_on ? {
    JOBVM_GITLAB = jsonencode({
      url                 = trimsuffix(var.gitlab.url, "/")
      projects            = var.gitlab.projects
      groups              = var.gitlab.groups
      unprotected_runners = var.gitlab.unprotected_runners
      launch              = var.gitlab.launch
      wait_timeout_s      = var.gitlab.wait_timeout_s
      install             = var.name
      install_id          = local.gitlab_install_id
      token_secret_prefix = local.gitlab_token_prefix
      cache_bucket        = var.gitlab.cache_bucket == null ? "" : var.gitlab.cache_bucket
      prune               = var.gitlab.prune
      rotate_days         = var.gitlab.rotate_days
      spot_retry          = var.gitlab.spot_retry
    })
    # The identity of the GitLab VMs (launcher.Config.GitLabServiceAccount).
    JOBVM_GITLAB_RUNNER_SA = google_service_account.gitlab_runner[0].email
  } : {}
  # The install-unique part of the runner names (gitlab.Config.InstallID):
  # two installs with the same name in two projects get other runner
  # names (review 2026-11-28 afternoon, finding 9). The hash does not
  # show the project ID.
  gitlab_install_id = substr(sha256("${var.project_id}/${var.name}"), 0, 8)
  # The account ID NAME-gitlab-runner has 30 characters at most. A name
  # of 17 to 19 characters gets NAME-gl-runner.
  gitlab_runner_sa_id = length("${var.name}-gitlab-runner") <= 30 ? "${var.name}-gitlab-runner" : "${var.name}-gl-runner"
  # The GitLab cache bucket of the runner VMs (cache_bucket).
  gitlab_cache_on = local.gitlab_on && try(var.gitlab.cache_bucket != null, false)
  # The maintain task: the runner janitor and the token rotation.
  gitlab_maintain_on = local.gitlab_on && try(var.gitlab.prune != "off" || var.gitlab.rotate_days > 0, false)
  # The IDs of the runner token secrets start with this prefix. The
  # controller makes one secret for each tag set runner. The "_" after
  # the name is the separator: var.name cannot have "_", so the prefix of
  # one install is never the start of the prefix of another install in
  # the project (names "a" and "a-gitlab-runner-b"; security review
  # 2026-11-28, finding 7).
  gitlab_token_prefix = "${var.name}_gitlab-runner-"
  gitlab_secret_env = local.gitlab_on ? merge(
    { JOBVM_GITLAB_TOKEN = var.gitlab.token_secret_id },
    var.gitlab.webhook_secret_id == null ? {} : { JOBVM_GITLAB_WEBHOOK_SECRET = var.gitlab.webhook_secret_id },
  ) : {}
}

resource "google_secret_manager_secret_iam_member" "gitlab" {
  for_each  = toset(values(local.gitlab_secret_env))
  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.controller.email}"
}

# The runner token store. Secret Manager checks secretmanager.secrets.create
# on the project, so this role has no name condition. With it alone, the
# controller can make an empty secret, but it cannot read, change or
# delete one.
resource "google_project_iam_custom_role" "gitlab_token_create" {
  count       = local.gitlab_on ? 1 : 0
  project     = var.project_id
  role_id     = "${replace(var.name, "-", "_")}_gitlab_token_create"
  title       = "JobVM GitLab token secret create (${var.name})"
  description = "Make the Secret Manager secrets of the GitLab runner tokens of install ${var.name}."
  permissions = ["secretmanager.secrets.create"]
}

resource "google_project_iam_member" "gitlab_token_create" {
  count   = local.gitlab_on ? 1 : 0
  project = var.project_id
  role    = google_project_iam_custom_role.gitlab_token_create[0].name
  member  = "serviceAccount:${google_service_account.controller.email}"
}

# Read, write and delete, only on the secrets with the token prefix. A
# Secret Manager resource name has the project number.
resource "google_project_iam_custom_role" "gitlab_tokens" {
  count       = local.gitlab_on ? 1 : 0
  project     = var.project_id
  role_id     = "${replace(var.name, "-", "_")}_gitlab_tokens"
  title       = "JobVM GitLab token secrets (${var.name})"
  description = "Read, add and delete the GitLab runner token secrets of install ${var.name}. The binding has a condition on the name prefix ${local.gitlab_token_prefix}."
  permissions = [
    "secretmanager.secrets.get",
    "secretmanager.secrets.delete",
    "secretmanager.versions.add",
    "secretmanager.versions.access",
    "secretmanager.versions.get",
  ]
}

resource "google_project_iam_member" "gitlab_tokens" {
  count   = local.gitlab_on ? 1 : 0
  project = var.project_id
  role    = google_project_iam_custom_role.gitlab_tokens[0].name
  member  = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title       = "${var.name} GitLab runner tokens"
    description = "Only the secrets whose ID starts with ${local.gitlab_token_prefix}."
    expression  = "resource.name.startsWith(\"projects/${data.google_project.this.number}/secrets/${local.gitlab_token_prefix}\")"
  }
}

resource "google_cloud_scheduler_job" "gitlab_poll" {
  count            = local.gitlab_on ? 1 : 0
  project          = var.project_id
  name             = "${var.name}-gitlab-poll"
  description      = "JobVM GitLab repair poll (preview)"
  region           = var.region
  schedule         = var.gitlab.poll_schedule
  time_zone        = "Etc/UTC"
  attempt_deadline = "120s"
  # The next poll is the retry.
  retry_config {
    retry_count = 0
  }
  http_target {
    http_method = "POST"
    uri         = "${local.task_target_url}/tasks/gitlab-poll"
    headers     = { "Content-Type" = "application/json" }
    body        = base64encode("{}")
    oidc_token {
      service_account_email = google_service_account.controller.email
      audience              = local.controller_url
    }
  }
  depends_on = [google_project_service.apis, google_cloud_run_v2_service.run, google_cloud_run_v2_service_iam_member.tasks_invoker]
}

# The maintain task (POST /tasks/gitlab-maintain): the runner janitor
# (gitlab.prune) and the token rotation (gitlab.rotate_days). Only when
# one of them is on.
resource "google_cloud_scheduler_job" "gitlab_maintain" {
  count            = local.gitlab_maintain_on ? 1 : 0
  project          = var.project_id
  name             = "${var.name}-gitlab-maintain"
  description      = "JobVM GitLab runner janitor and token rotation (preview)"
  region           = var.region
  schedule         = var.gitlab.maintain_schedule
  time_zone        = "Etc/UTC"
  attempt_deadline = "300s"
  # The next run is the retry.
  retry_config {
    retry_count = 0
  }
  http_target {
    http_method = "POST"
    uri         = "${local.task_target_url}/tasks/gitlab-maintain"
    headers     = { "Content-Type" = "application/json" }
    body        = base64encode("{}")
    oidc_token {
      service_account_email = google_service_account.controller.email
      audience              = local.controller_url
    }
  }
  depends_on = [google_project_service.apis, google_cloud_run_v2_service.run, google_cloud_run_v2_service_iam_member.tasks_invoker]
}

# --- The service account of the GitLab VMs -----------------------------------
#
# A GitLab VM runs with strict isolation: its job user cannot read the
# metadata token. A GitHub VM in standard isolation can. So the GitLab
# rights (the cache bucket and signBlob) are on this account only, not on
# the runner service account of the GitHub VMs. This account has the
# rights that the agent needs (logs, metrics, traces, the bundles, the
# collector secrets, the registry mirrors). It has no right on the GitHub
# cache bucket and on the Docker layer cache.

resource "google_service_account" "gitlab_runner" {
  count        = local.gitlab_on ? 1 : 0
  project      = var.project_id
  account_id   = local.gitlab_runner_sa_id
  display_name = "JobVM GitLab runner VMs"
}

# The controller attaches this account to the GitLab VMs.
resource "google_service_account_iam_member" "controller_uses_gitlab_runner" {
  count              = local.gitlab_on ? 1 : 0
  service_account_id = google_service_account.gitlab_runner[0].name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_project_iam_member" "gitlab_runner" {
  for_each = local.gitlab_on ? toset(local.repo_sa_project_roles) : toset([])
  project  = var.project_id
  role     = each.value
  member   = "serviceAccount:${google_service_account.gitlab_runner[0].email}"
}

# The cache server and the collector bundles.
resource "google_storage_bucket_iam_member" "gitlab_runner_artifacts" {
  count  = local.gitlab_on && (var.enable_cache || local.otelcol_on) ? 1 : 0
  bucket = google_storage_bucket.artifacts.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.gitlab_runner[0].email}"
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

resource "google_secret_manager_secret_iam_member" "gitlab_runner_otelcol" {
  for_each  = local.gitlab_on ? local.otelcol_secrets : toset([])
  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.gitlab_runner[0].email}"
}

resource "google_secret_manager_secret_iam_member" "gitlab_runner_profile_export" {
  count     = local.gitlab_on && local.ebpf_profile_export_secret != "" ? 1 : 0
  project   = var.project_id
  secret_id = local.ebpf_profile_export_secret
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.gitlab_runner[0].email}"
}

resource "google_artifact_registry_repository_iam_member" "gitlab_runner_mirror" {
  for_each   = local.gitlab_on ? local.registry_mirrors : {}
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.mirror[each.key].name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.gitlab_runner[0].email}"
}

# The GitLab cache (design section 8). With no key file, gitlab-runner
# signs the cache URLs with the VM credentials, so the GitLab runner
# service account needs iam.serviceAccounts.signBlob on itself. This role
# has only that permission, and the binding is on the GitLab runner
# service account, not on the project.
resource "google_project_iam_custom_role" "gitlab_cache_sign" {
  count       = local.gitlab_cache_on ? 1 : 0
  project     = var.project_id
  role_id     = "${replace(var.name, "-", "_")}_gitlab_cache_sign"
  title       = "JobVM GitLab cache URL signing (${var.name})"
  description = "Sign the GitLab cache URLs as the GitLab runner service account of install ${var.name}."
  permissions = ["iam.serviceAccounts.signBlob"]
}

resource "google_service_account_iam_member" "gitlab_cache_sign" {
  count              = local.gitlab_cache_on ? 1 : 0
  service_account_id = google_service_account.gitlab_runner[0].name
  role               = google_project_iam_custom_role.gitlab_cache_sign[0].name
  member             = "serviceAccount:${google_service_account.gitlab_runner[0].email}"
}

# The object rights on the GitLab cache bucket only, for the GitLab VMs
# only. The GitHub job VMs have the runner service account: they cannot
# read or write the GitLab cache.
resource "google_storage_bucket_iam_member" "gitlab_cache" {
  count  = local.gitlab_cache_on ? 1 : 0
  bucket = var.gitlab.cache_bucket
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.gitlab_runner[0].email}"
}
