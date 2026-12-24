# --- Repository service accounts (https://jobvm.dev/docs/cloud-access) ---
#
# var.repo_service_accounts maps "owner/repo" or "owner/*" to a service
# account that the customer creates and gives the cloud access of that
# repository. The controller starts the VMs of these jobs with that account
# instead of the runner service account.
#
# This file grants:
#   - the controller roles/iam.serviceAccountUser on each account (always;
#     without it, the VM create fails),
#   - each account the roles that the JobVM agent on the VM needs (only
#     with repo_service_accounts_grant_roles = true, the default). These
#     are the same roles as the runner service account has.
#
# It never grants the cloud access of the repository itself. That is the
# customer's choice, on the customer's resources.

locals {
  repo_sas = toset(values(var.repo_service_accounts))
  # NAME@PROJECT.iam.gserviceaccount.com -> PROJECT
  repo_sa_project = { for sa in local.repo_sas : sa => regex("@([a-z0-9-]+)[.]iam[.]gserviceaccount[.]com$", sa)[0] }
  repo_sa_grant   = var.repo_service_accounts_grant_roles ? local.repo_sas : toset([])
  repo_sa_project_roles = concat(
    ["roles/logging.logWriter", "roles/monitoring.metricWriter"],
    contains(["gcp", "both"], var.vm_telemetry) ? ["roles/telemetry.tracesWriter"] : [],
  )
}

# Checks that Terraform cannot do in a variable validation (they need other
# values of the module). The controller does the same checks at start.
resource "terraform_data" "repo_service_accounts_rules" {
  count = length(var.repo_service_accounts) > 0 ? 1 : 0
  input = var.repo_service_accounts
  lifecycle {
    precondition {
      condition     = !contains(values(var.repo_service_accounts), google_service_account.controller.email)
      error_message = "repo_service_accounts must not name the controller service account: job code would get its rights."
    }
    precondition {
      # With organization runners, GitHub can give the VM of one job a job
      # of another repository of the owner. With "auto", the controller
      # uses an owner/repo key only for a personal account and logs a
      # warning at start.
      condition     = var.runner_scope != "org" || alltrue([for k in keys(var.repo_service_accounts) : endswith(k, "/*")])
      error_message = "With runner_scope = \"org\", repo_service_accounts allows only \"owner/*\" keys."
    }
  }
}

# The controller attaches each account to the VMs of its repositories.
resource "google_service_account_iam_member" "controller_uses_repo_sa" {
  for_each           = local.repo_sas
  service_account_id = "projects/${local.repo_sa_project[each.value]}/serviceAccounts/${each.value}"
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.controller.email}"
}

# The JobVM floor: the same roles as the runner service account.

resource "google_project_iam_member" "repo_sa" {
  for_each = { for p in setproduct(local.repo_sa_grant, local.repo_sa_project_roles) : "${p[0]} ${p[1]}" => p }
  project  = var.project_id
  role     = each.value[1]
  member   = "serviceAccount:${each.value[0]}"
}

# The cache server and the collector bundles.
resource "google_storage_bucket_iam_member" "repo_sa_artifacts" {
  for_each = var.enable_cache || local.otelcol_on ? local.repo_sa_grant : toset([])
  bucket   = google_storage_bucket.artifacts.name
  role     = "roles/storage.objectViewer"
  member   = "serviceAccount:${each.value}"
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

# Direct cache mode only (cache_keyless = false), as for the runner account.
# The per-job profile files (ebpf_profiling.tf): legacy only
# (ebpf_profiles_legacy_upload), as the runner service account. The
# current plugin uses the signed upload policy of the controller.
resource "google_storage_bucket_iam_member" "repo_sa_profiles" {
  for_each = local.ebpf_profiles_on && var.ebpf_profiles_legacy_upload ? local.repo_sa_grant : toset([])
  bucket   = google_storage_bucket.profiles[0].name
  role     = "roles/storage.objectCreator"
  member   = "serviceAccount:${each.value}"
}

resource "google_storage_bucket_iam_member" "repo_sa_cache" {
  for_each = var.enable_cache && !var.cache_keyless ? local.repo_sa_grant : toset([])
  bucket   = google_storage_bucket.cache[0].name
  role     = "roles/storage.objectUser"
  member   = "serviceAccount:${each.value}"
}

resource "google_artifact_registry_repository_iam_member" "repo_sa_mirror" {
  for_each   = { for p in setproduct(keys(local.registry_mirrors), local.repo_sa_grant) : "${p[0]} ${p[1]}" => p }
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.mirror[each.value[0]].name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${each.value[1]}"
}

# With docker_layer_cache_per_account = false, the Docker layer cache is
# one repository for all jobs, and a mapped account gets the same write
# access as the runner account. This keeps the cross-repository write
# risk of https://jobvm.dev/docs/docker-cache ("Isolation"). With true (the default),
# each mapped account writes only its own repository (docker_cache.tf).
resource "google_artifact_registry_repository_iam_member" "repo_sa_buildcache" {
  for_each   = var.docker_layer_cache && !var.docker_layer_cache_per_account ? local.repo_sa_grant : toset([])
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.buildcache[0].name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${each.value}"
}

resource "google_secret_manager_secret_iam_member" "repo_sa_otelcol" {
  for_each  = { for p in setproduct(tolist(local.otelcol_secrets), local.repo_sa_grant) : "${p[0]} ${p[1]}" => p }
  project   = var.project_id
  secret_id = each.value[0]
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${each.value[1]}"
}
