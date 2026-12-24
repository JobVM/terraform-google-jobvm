# --- Docker layer cache (https://jobvm.dev/docs/docker-cache) ---
# One Artifact Registry standard Docker repository for BuildKit cache
# exports (cache-to: type=registry). A job with the label extras=docker-cache
# (RunsOn: extras=ecr-cache) gets a credential helper for this repository
# and the env vars JOBVM_DOCKER_CACHE, JOBVM_DOCKER_CACHE_REF and
# RUNS_ON_ECR_CACHE. Cleanup policies delete old data.
#
# Isolation: Artifact Registry IAM is per repository, not per image path.
# All runner VMs use one service account. Thus a job of one GitHub
# repository can write the cache of another repository. One AR repository
# per GitHub owner does not change this while the service account is the
# same. See https://jobvm.dev/docs/docker-cache, "Isolation".
#
# A repository service account (repo_service_accounts) gets its own AR
# repository NAME-bc-<hash> when docker_layer_cache_per_account = true
# (the default). Only that account can write it, and the account gets no
# write access to the shared repository (a fix of a security review). A
# job of one repository then cannot poison the cache of another one.
#
# The gate (docker_layer_cache_gate, https://jobvm.dev/docs/docker-cache):
# the controller serves the
# Docker registry API at /v2/ and writes the repository NAME-buildcache-gate
# with its own account. The default branch writes the main scope; other
# refs write a scope of their own. The
# runner accounts get no role on that repository and lose the writer role
# on the repositories above.

variable "docker_layer_cache" {
  description = "Create the Artifact Registry Docker repository NAME-buildcache for BuildKit layer caches (cache-to: type=registry). Jobs use it with the label extras=docker-cache (RunsOn: extras=ecr-cache). Storage is billed (about 0.10 USD per GB-month); the cleanup policies limit it. See https://jobvm.dev/docs/docker-cache."
  type        = bool
  default     = true
}

variable "docker_layer_cache_per_account" {
  description = "Give each repository service account its own Docker layer cache repository NAME-bc-<hash> (repo_service_accounts, with repo_service_accounts_grant_roles). Only that account can write it. The account gets no write access to the shared repository. false: the mapped accounts write the shared repository (the behavior before 2026-11-22). See https://jobvm.dev/docs/docker-cache, \"Isolation\"."
  type        = bool
  default     = true
}

variable "docker_layer_cache_all_jobs" {
  description = "Set up the Docker layer cache (credential helper and env vars) on every job, also without the label extras=docker-cache. The setup pushes nothing; a workflow must still set cache-to."
  type        = bool
  default     = false
}

variable "docker_layer_cache_auto" {
  description = "Automatic Docker layer cache. When true, the agent adds a BuildKit layer cache to each docker buildx build and docker/build-push-action that sets no cache-from or cache-to. The cache uses mode=max and one scope for each Dockerfile. docker_layer_cache_backend selects where the cache goes. It needs a builder with the docker-container driver (docker/setup-buildx-action). A job turns it off with the env JOBVM_DOCKER_CACHE_AUTO=false. The default is true since 2026-11-28: with the backend gha, a pull request job cannot change the cache that a build of the default branch imports. With the backend registry, each job can write each cache tag; turn it on only when each person who can run a job may change each image. See https://jobvm.dev/docs/docker-cache, \"Automatic cache\" and \"Isolation\"."
  type        = bool
  default     = true
}

variable "docker_layer_cache_backend" {
  description = "The backend of the automatic Docker layer cache (docker_layer_cache_auto). \"gha\" (the default): the BuildKit cache type=gha on the JobVM cache server of the VM, in the cache bucket, with the ref scopes and the token binding of the keyless cache. A pull request reads the cache of its base branch and writes its own scope; a fork and pull_request_target only read. It needs enable_cache = true and no registry repository. \"registry\": a BuildKit registry cache in the Artifact Registry repository NAME-buildcache; each job can write each cache tag. \"gate\": a registry cache through the controller gate (needs docker_layer_cache_gate = true; for clients that need a registry). See https://jobvm.dev/docs/docker-cache, \"Automatic cache\"."
  type        = string
  default     = "gha"
  validation {
    condition     = contains(["gha", "registry", "gate"], var.docker_layer_cache_backend)
    error_message = "docker_layer_cache_backend must be \"gha\", \"registry\" or \"gate\"."
  }
  validation {
    condition     = var.docker_layer_cache_backend != "gate" || var.docker_layer_cache_gate
    error_message = "docker_layer_cache_backend = \"gate\" needs docker_layer_cache_gate = true."
  }
  validation {
    condition     = var.docker_layer_cache_backend == "gha" || var.docker_layer_cache
    error_message = "docker_layer_cache_backend = \"registry\" or \"gate\" needs docker_layer_cache = true (the Artifact Registry repository)."
  }
}

variable "docker_layer_cache_gate" {
  description = "The gated Docker layer cache: the controller serves the Docker registry API at /v2/ and is the only writer of a new repository NAME-buildcache-gate. A job of the default branch writes the main scope. Another ref (a pull request, a branch, a tag) writes its own ref scope and reads its scope and then the main scope. A fork pull request only reads (see docker_layer_cache_fork_writes). The runner service accounts lose the writer role on the other cache repositories. Needs cache_keyless = true. The controller service then uses end-to-end HTTP/2 (h2c), and each layer push goes through the controller. See https://jobvm.dev/docs/docker-cache, \"The gate\"."
  type        = bool
  default     = false
}

variable "docker_layer_cache_fork_writes" {
  description = "With docker_layer_cache_gate: a pull request from a fork writes its own ref scope (refs/OWNER/REPO/pr-N) and reads it, then the main scope. The controller finds N with the GitHub API (the open pull requests with the head repository, branch and commit of the run), never from the VM. No match, more than one match or an API error: the job only reads. A pull_request_target run never writes. A fork can fill its own scope; docker_layer_cache_ref_days deletes it. The VM write ref also lets the actions cache save to the scope of the pull request, as on GitHub-hosted runners. The App needs \"Pull requests: read\" (the JobVM manifest does not ask for it; add it by hand). The public repository guard refuses fork runs of public repositories, so this setting applies to private repositories. false: a fork pull request only reads. See https://jobvm.dev/docs/docker-cache, \"The gate\"."
  type        = bool
  default     = false
  validation {
    condition     = !var.docker_layer_cache_fork_writes || var.docker_layer_cache_gate
    error_message = "docker_layer_cache_fork_writes needs docker_layer_cache_gate = true."
  }
}

variable "docker_layer_cache_ref_days" {
  description = "With docker_layer_cache_gate: delete the versions of the ref scopes (pull requests, branches, tags; package prefix refs/) this number of days after their upload. 0: only docker_layer_cache_days applies."
  type        = number
  default     = 7
  validation {
    condition     = var.docker_layer_cache_ref_days >= 0
    error_message = "docker_layer_cache_ref_days must be 0 or more."
  }
}

variable "docker_layer_cache_days" {
  description = "Delete versions in the Docker layer cache repository this number of days after their upload. 0 keeps them. Artifact Registry runs cleanup about once a day."
  type        = number
  default     = 14
  validation {
    condition     = var.docker_layer_cache_days >= 0
    error_message = "docker_layer_cache_days must be 0 or more."
  }
}

variable "docker_layer_cache_untagged_days" {
  description = "Delete untagged versions (old cache manifests that a new export replaced) in the Docker layer cache repository after this number of days. 0 keeps them."
  type        = number
  default     = 2
  validation {
    condition     = var.docker_layer_cache_untagged_days >= 0
    error_message = "docker_layer_cache_untagged_days must be 0 or more."
  }
}

variable "docker_layer_cache_keep_recent" {
  description = "Protect the newest versions of each image (package) in the Docker layer cache repository from the age cleanup. 0 adds no keep policy. Artifact Registry cannot set a maximum count; a keep policy only protects."
  type        = number
  default     = 0
  validation {
    condition     = var.docker_layer_cache_keep_recent >= 0
    error_message = "docker_layer_cache_keep_recent must be 0 or more."
  }
}

locals {
  # The automatic cache (JOBVM_DOCKER_CACHE_AUTO). The backend gha needs
  # the cache server (enable_cache); registry and gate need the registry
  # repository.
  docker_cache_auto = var.docker_layer_cache_auto && (var.docker_layer_cache_backend == "gha" ? var.enable_cache : var.docker_layer_cache)
  # The gate. It uses the VM check of the keyless cache; the
  # precondition of the gate repository refuses a plan without it.
  docker_cache_gate = var.docker_layer_cache && var.docker_layer_cache_gate
  # The gate repository (JOBVM_DOCKER_CACHE_GATE), or "".
  docker_cache_gate_repo = local.docker_cache_gate ? "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.buildcache_gate[0].repository_id}" : ""
  # The controller passes this to the VMs (metadata jobvm-docker-cache-repo).
  docker_cache_repo = var.docker_layer_cache ? "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.buildcache[0].repository_id}" : ""
  # The mapped accounts with their own cache repository.
  buildcache_accounts = var.docker_layer_cache && var.docker_layer_cache_per_account ? local.repo_sa_grant : toset([])
  # Service account -> its cache repository. The controller puts it in
  # the metadata of the VMs with that account (JOBVM_DOCKER_CACHE_ACCOUNTS).
  docker_cache_accounts = {
    for sa in local.buildcache_accounts :
    sa => "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.buildcache_account[sa].repository_id}"
  }
}

resource "google_artifact_registry_repository" "buildcache" {
  count         = var.docker_layer_cache ? 1 : 0
  project       = var.project_id
  location      = var.region
  repository_id = "${var.name}-buildcache"
  description   = "JobVM Docker layer cache (BuildKit cache-to type=registry). Data expires; see https://jobvm.dev/docs/docker-cache."
  format        = "DOCKER"
  mode          = "STANDARD_REPOSITORY"
  labels        = { jobvm = "docker-cache" }
  # CMEK (cmek.tf). A change replaces the repository.
  kms_key_name = local.kms_key != "" ? local.kms_key : null

  # No docker_config block: a cache export replaces its tag on each build,
  # so the tags must be mutable, and mutable is the default. The API
  # returns no docker_config for the default, so a block with
  # immutable_tags = false gave a change in each plan after the apply
  # (fresh-install report, finding 12).

  vulnerability_scanning_config {
    enablement_config = "DISABLED"
  }

  cleanup_policy_dry_run = false
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_days > 0 ? [1] : []
    content {
      id     = "delete-old"
      action = "DELETE"
      condition {
        tag_state  = "ANY"
        older_than = "${var.docker_layer_cache_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_untagged_days > 0 ? [1] : []
    content {
      id     = "delete-untagged"
      action = "DELETE"
      condition {
        tag_state  = "UNTAGGED"
        older_than = "${var.docker_layer_cache_untagged_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_keep_recent > 0 ? [1] : []
    content {
      id     = "keep-recent"
      action = "KEEP"
      most_recent_versions {
        keep_count = var.docker_layer_cache_keep_recent
      }
    }
  }

  depends_on = [google_project_service.registries, google_kms_crypto_key_iam_member.agents]
}

# The runner VMs push to and pull from this repository only. The writer
# role cannot delete versions; the cleanup policies delete them. With the
# gate, the runner account has no role here: a pull request job could
# else write a tag that a workflow reads with a direct path.
resource "google_artifact_registry_repository_iam_member" "runner_buildcache" {
  count      = var.docker_layer_cache && !local.docker_cache_gate ? 1 : 0
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.buildcache[0].name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.runner.email}"
}

# One repository for each mapped service account. The same
# cleanup policies as the shared repository.
resource "google_artifact_registry_repository" "buildcache_account" {
  for_each      = local.buildcache_accounts
  project       = var.project_id
  location      = var.region
  repository_id = "${var.name}-bc-${substr(sha256(each.value), 0, 12)}"
  description   = "JobVM Docker layer cache of the VMs with the service account ${each.value}. Data expires; see https://jobvm.dev/docs/docker-cache."
  format        = "DOCKER"
  mode          = "STANDARD_REPOSITORY"
  labels        = { jobvm = "docker-cache" }
  # CMEK (cmek.tf). A change replaces the repository.
  kms_key_name = local.kms_key != "" ? local.kms_key : null

  # No docker_config block: mutable tags are the default (see buildcache).

  vulnerability_scanning_config {
    enablement_config = "DISABLED"
  }

  cleanup_policy_dry_run = false
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_days > 0 ? [1] : []
    content {
      id     = "delete-old"
      action = "DELETE"
      condition {
        tag_state  = "ANY"
        older_than = "${var.docker_layer_cache_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_untagged_days > 0 ? [1] : []
    content {
      id     = "delete-untagged"
      action = "DELETE"
      condition {
        tag_state  = "UNTAGGED"
        older_than = "${var.docker_layer_cache_untagged_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_keep_recent > 0 ? [1] : []
    content {
      id     = "keep-recent"
      action = "KEEP"
      most_recent_versions {
        keep_count = var.docker_layer_cache_keep_recent
      }
    }
  }

  depends_on = [google_project_service.registries, google_kms_crypto_key_iam_member.agents]
}

resource "google_artifact_registry_repository_iam_member" "repo_sa_buildcache_own" {
  for_each   = local.docker_cache_gate ? toset([]) : local.buildcache_accounts
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.buildcache_account[each.value].name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${each.value}"
}

# The gate repository. Only the controller account writes it.
# Package names: main/OWNER/REPO[/SUB] (the default branch) and
# refs/OWNER/REPO/SLUG[/SUB] (other refs).
resource "google_artifact_registry_repository" "buildcache_gate" {
  count         = local.docker_cache_gate ? 1 : 0
  project       = var.project_id
  location      = var.region
  repository_id = "${var.name}-buildcache-gate"
  description   = "JobVM Docker layer cache behind the controller gate (main and ref scopes). Data expires; see https://jobvm.dev/docs/docker-cache."
  format        = "DOCKER"
  mode          = "STANDARD_REPOSITORY"
  labels        = { jobvm = "docker-cache" }
  # CMEK (cmek.tf). A change replaces the repository.
  kms_key_name = local.kms_key != "" ? local.kms_key : null

  # No docker_config block: mutable tags are the default (see buildcache).

  vulnerability_scanning_config {
    enablement_config = "DISABLED"
  }

  cleanup_policy_dry_run = false
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_days > 0 ? [1] : []
    content {
      id     = "delete-old"
      action = "DELETE"
      condition {
        tag_state  = "ANY"
        older_than = "${var.docker_layer_cache_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    # The ref scopes (pull requests, branches, tags) expire sooner.
    for_each = var.docker_layer_cache_ref_days > 0 ? [1] : []
    content {
      id     = "delete-refs"
      action = "DELETE"
      condition {
        tag_state             = "ANY"
        package_name_prefixes = ["refs/"]
        older_than            = "${var.docker_layer_cache_ref_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_untagged_days > 0 ? [1] : []
    content {
      id     = "delete-untagged"
      action = "DELETE"
      condition {
        tag_state  = "UNTAGGED"
        older_than = "${var.docker_layer_cache_untagged_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    for_each = var.docker_layer_cache_keep_recent > 0 ? [1] : []
    content {
      id     = "keep-recent"
      action = "KEEP"
      most_recent_versions {
        keep_count = var.docker_layer_cache_keep_recent
      }
    }
  }

  lifecycle {
    precondition {
      condition     = local.cache_keyless
      error_message = "docker_layer_cache_gate needs the keyless cache (enable_cache = true and cache_keyless = true): the gate uses its VM check."
    }
  }

  depends_on = [google_project_service.registries, google_kms_crypto_key_iam_member.agents]
}

# The controller is the only writer of the gate repository.
resource "google_artifact_registry_repository_iam_member" "controller_buildcache_gate" {
  count      = local.docker_cache_gate ? 1 : 0
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.buildcache_gate[0].name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.controller.email}"
}

output "docker_layer_cache_gate_repo" {
  description = "The gate repository of the Docker layer cache (REGION-docker.pkg.dev/PROJECT/REPO), or null. Jobs reach it only through the controller (/v2/)."
  value       = local.docker_cache_gate ? local.docker_cache_gate_repo : null
}

output "docker_layer_cache_repo" {
  description = "The Docker layer cache repository (REGION-docker.pkg.dev/PROJECT/REPO), or null. Jobs get OWNER/REPO paths under it in JOBVM_DOCKER_CACHE."
  value       = var.docker_layer_cache ? local.docker_cache_repo : null
}
