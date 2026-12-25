# --- Console (admin UI at /console) -----------------------------------------
#
# Off by default. See https://jobvm.dev/docs/cli. Two access modes:
# - enable_console = true: /console on the controller service, login with a
#   random token in Secret Manager (<name>-console-token). Read it with:
#     gcloud secrets versions access latest --secret=<name>-console-token
# - console_iap_members = ["user:you@example.com", ...]: a second Cloud Run
#   service, <name>-console (JOBVM_ROLE=console), behind Cloud Run direct
#   Identity-Aware Proxy (IAP). Only the IAP service agent has
#   roles/run.invoker on <name>-console, and only <name>-console trusts
#   X-Goog-Authenticated-User-Email.

variable "enable_console" {
  description = "Serve the read-only admin console at /console on the controller (overview, doctor checks, GitHub credentials, onboarding). Login with the token in the secret <name>-console-token. Also grants the controller read-only viewer roles, so that the console checks can run."
  type        = bool
  default     = false
}

variable "console_iap_members" {
  description = "Serve the admin console behind Identity-Aware Proxy (IAP) on a second Cloud Run service, NAME-console (JOBVM_ROLE=console), and grant these Google IAM members roles/iap.httpsResourceAccessor on it (for example [\"user:you@example.com\", \"group:platform@example.com\"]). Empty (the default): off; no console service and no IAP API. When not empty, the console is on, NAME-console trusts X-Goog-Authenticated-User-Email behind IAP (invoker IAM check on, roles/run.invoker for the IAP service agent only), and the controller service does not trust IAP headers (and serves /console only when enable_console is also true)."
  type        = list(string)
  default     = []
  nullable    = false
  validation {
    condition     = alltrue([for m in var.console_iap_members : !contains(["allUsers", "allAuthenticatedUsers"], trimspace(m)) && can(regex("^(user|group|domain|serviceAccount|principal|principalSet):\\S+$", m))])
    error_message = "Each console_iap_members item must be a Google IAM member (user:..., group:..., domain:..., serviceAccount:..., principal:... or principalSet:...), never allUsers or allAuthenticatedUsers."
  }
}

locals {
  console_iap = length(var.console_iap_members) > 0
  console_on  = var.enable_console || local.console_iap
  console_url = "https://${var.name}-console-${data.google_project.this.number}.${var.region}.run.app"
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
  for_each = local.console_on ? toset([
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

# The IAP service agent. In a new project Google creates it only at the
# first IAP use, so the invoker grant below could fail without this resource.
resource "google_project_service_identity" "iap" {
  count      = local.console_iap ? 1 : 0
  provider   = google-beta
  project    = var.project_id
  service    = "iap.googleapis.com"
  depends_on = [google_project_service.apis]
}

# Only the IAP service agent can invoke NAME-console. Cloud Run checks its
# token before the container sees X-Goog-Authenticated-User-Email.
resource "google_cloud_run_v2_service_iam_member" "console_iap_invoker" {
  count      = local.console_iap ? 1 : 0
  project    = var.project_id
  location   = var.region
  name       = google_cloud_run_v2_service.run["console"].name
  role       = "roles/run.invoker"
  member     = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-iap.iam.gserviceaccount.com"
  depends_on = [google_project_service_identity.iap]
}

resource "google_iap_web_cloud_run_service_iam_member" "console" {
  for_each               = toset(var.console_iap_members)
  project                = var.project_id
  location               = var.region
  cloud_run_service_name = google_cloud_run_v2_service.run["console"].name
  role                   = "roles/iap.httpsResourceAccessor"
  member                 = each.value
  depends_on             = [google_project_service.apis]
}

output "console_url" {
  description = "The admin console (when enable_console is true or console_iap_members is not empty). With console_iap_members, this is the IAP console service URL; else the login token is in the secret <name>-console-token."
  value       = local.console_iap ? "${google_cloud_run_v2_service.run["console"].uri}/console" : (var.enable_console ? "${google_cloud_run_v2_service.run["controller"].uri}/console" : null)
}
