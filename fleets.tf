# Fleets: the catalog for the controller, and the scale set listener.
#
# The catalog goes to the controller in the environment variable
# JOBVM_CATALOG (JSON). A catalog change deploys a new Cloud Run revision,
# so a rollback restores the old catalog too.
#
# The listener runs the pull intake (GitHub runner scale sets). GitHub
# allows one message session per scale set, so exactly one listener
# instance runs: min and max instances are 1. The CPU is always allocated,
# because the long poll runs outside of requests. The listener sends
# launch tasks to the controller through Cloud Tasks.

locals {
  # The pool policy and max_usd_month go to the catalog only when they
  # are not the default, so that an older controller image (which does not
  # know the keys) still reads the catalog. A pool with no mode has no mode
  # key: the controller then stops a spot pool and suspends an on-demand
  # pool.
  pool_json = { for k, p in merge(
    { for n, v in var.runner_presets : "p/${n}" => v.pool if v.pool != null },
    { for n, v in var.fleets : "f/${n}" => v.pool if v.pool != null },
    ) : k => merge(
    { for a, v in p : a => v if !contains(["policy", "max_usd_month", "forge"], a) && !(a == "mode" && v == null) },
    coalesce(p.policy, var.pool_policy) == "static" ? {} : { policy = coalesce(p.policy, var.pool_policy) },
    p.max_usd_month > 0 ? { max_usd_month = p.max_usd_month } : {},
    p.forge == null || p.forge == "github" ? {} : { forge = p.forge },
  ) }
  catalog_json = jsonencode(merge({
    presets       = { for n, v in var.runner_presets : n => merge(v, { pool = v.pool == null ? null : local.pool_json["p/${n}"] }) }
    fleets        = { for n, v in var.fleets : n => merge(v, { pool = v.pool == null ? null : local.pool_json["f/${n}"] }) }
    images        = var.images
    scale_set_url = var.scale_set_url
    repo_limits   = var.repo_config_limits
    },
    # The default hot pool (pool_default). The key
    # is in the catalog only when the pool is on: an older controller
    # refuses an unknown key, also with the value null.
    var.pool_default.enabled ? {
      default_pool = {
        size          = var.pool_default.size
        labels        = var.pool_default.labels
        timezone      = var.pool_default.timezone
        hours         = var.pool_default.hours
        days          = var.pool_default.days
        spot          = var.pool_default.spot
        max_usd_month = var.pool_default.max_usd_month
      }
    } : {},
  ))
  scale_sets = length([for k, f in var.fleets : k if f.scale_set]) > 0
}

resource "google_secret_manager_secret_iam_member" "scale_set_token" {
  count     = var.scale_set_token_secret_id == null ? 0 : 1
  project   = var.project_id
  secret_id = var.scale_set_token_secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_cloud_run_v2_service" "listener" {
  count               = local.scale_sets ? 1 : 0
  project             = var.project_id
  name                = "${var.name}-listener"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_INTERNAL_ONLY"
  deletion_protection = false
  labels              = { jobvm = "listener", jobvm-install = lower(var.name) }

  template {
    service_account = google_service_account.controller.email
    scaling {
      min_instance_count = 1
      max_instance_count = 1
    }
    containers {
      image = local.controller_image
      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle          = false # CPU always allocated: the listener works between requests
        startup_cpu_boost = true
      }
      env {
        name  = "JOBVM_ROLE"
        value = "listener"
      }
      env {
        name  = "JOBVM_PROJECT"
        value = var.project_id
      }
      env {
        name  = "JOBVM_INSTALL"
        value = var.name
      }
      env {
        name  = "JOBVM_REGION"
        value = var.region
      }
      env {
        name  = "JOBVM_CATALOG"
        value = local.catalog_json
      }
      env {
        name  = "JOBVM_TASKS_QUEUE"
        value = local.tasks_queue_ids
      }
      env {
        # The listener queues the cleanup of a scale set job here.
        name  = "JOBVM_TASKS_COMPLETION_QUEUE"
        value = local.tasks_completion_queue_ids
      }
      env {
        name  = "JOBVM_TASKS_SA"
        value = google_service_account.controller.email
      }
      env {
        # The tasks go to the controller, not to the listener. The
        # controller URL is also the OIDC audience of the tasks.
        name  = "JOBVM_SERVICE_URL"
        value = local.controller_url
      }
      dynamic "env" {
        # With tasks_service: the tasks go to the tasks service.
        for_each = var.tasks_service ? [1] : []
        content {
          name  = "JOBVM_TASKS_URL"
          value = local.tasks_url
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
        # The App from the setup page. Restart the listener after the setup.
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
    }
  }
  depends_on = [
    google_project_service.apis,
    google_secret_manager_secret_iam_member.controller,
    google_secret_manager_secret_iam_member.scale_set_token,
    google_cloud_run_v2_service.run,
  ]
}
