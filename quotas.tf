# --- Quotas -------------------------------------------------------------------
#
# The doctor (gcp.quota, jobvm quota) and the console read quota limits.
# The Compute Engine API does not list the newer quotas: the vCPUs of the
# newer machine families (CPUS-PER-VM-FAMILY, for example C4A) and the
# Hyperdisk capacity (HDB-TOTAL-GB). Only the Cloud Quotas API reads them.
# See https://jobvm.dev/docs/quotas.

resource "google_project_service" "cloudquotas" {
  project            = var.project_id
  service            = "cloudquotas.googleapis.com"
  disable_on_destroy = false
}

variable "quota_forecast" {
  description = "Compare 7-day peak use against regional quotas (vCPUs, family vCPUs, instances, addresses, disk GB). Emits jobvm_quota_headroom and quota.headroom above alerts.quota_ratio (default 0.8). Grants roles/cloudquotas.viewer. See https://jobvm.dev/docs/quotas."
  type        = bool
  default     = true
}

# Read-only: the console shows the quota limits and the state of the quota
# requests, and the quota forecast reads the limits of the newer quotas.
# The controller cannot send a quota request (no
# cloudquotas.quotas.update). The operator sends requests with
# "jobvm quota request" and the operator's own credentials.
resource "google_project_iam_member" "console_quota_viewer" {
  count   = local.console_on || var.quota_forecast ? 1 : 0
  project = var.project_id
  role    = "roles/cloudquotas.viewer"
  member  = "serviceAccount:${google_service_account.controller.email}"
}
