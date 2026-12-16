# --- Console (admin UI at /console) -----------------------------------------
#
# Off by default. See https://jobvm.dev/docs/cli. The console is a part of the
# controller: no extra service, no data leaves the project. Login: a random
# token in Secret Manager. Read it with:
#   gcloud secrets versions access latest --secret=<name>-console-token

variable "enable_console" {
  description = "Serve the read-only admin console at /console on the controller (overview, doctor checks, GitHub credentials, onboarding). Login with the token in the secret <name>-console-token. Also grants the controller read-only viewer roles, so that the console checks can run."
  type        = bool
  default     = false
}

resource "random_password" "console_token" {
  count   = var.enable_console ? 1 : 0
  length  = 32
  special = false
}

resource "google_secret_manager_secret" "console_token" {
  count     = var.enable_console ? 1 : 0
  project   = var.project_id
  secret_id = "${var.name}-console-token"
  replication {
    auto {}
  }
  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "console_token" {
  count       = var.enable_console ? 1 : 0
  secret      = google_secret_manager_secret.console_token[0].id
  secret_data = random_password.console_token[0].result
}

resource "google_secret_manager_secret_iam_member" "console_token" {
  count     = var.enable_console ? 1 : 0
  project   = var.project_id
  secret_id = google_secret_manager_secret.console_token[0].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.controller.email}"
}

# Read-only roles for the console checks. Without them the checks show SKIP.
resource "google_project_iam_member" "console_viewer" {
  for_each = var.enable_console ? toset([
    "roles/run.viewer",
    "roles/cloudtasks.viewer",
    "roles/cloudscheduler.viewer",
    "roles/logging.viewer",
    "roles/compute.networkViewer",
  ]) : toset([])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.controller.email}"
}

output "console_url" {
  description = "The admin console (when enable_console is true). The login token is in the secret <name>-console-token."
  value       = var.enable_console ? "${google_cloud_run_v2_service.run["controller"].uri}/console" : null
}
