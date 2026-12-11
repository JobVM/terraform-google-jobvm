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
  description = "The janitor compares the peak quota use of the last 7 days with the regional quotas of the install plan. The quotas are vCPUs, family vCPUs, instances, in-use addresses and disk GB. The janitor writes the metric jobvm_quota_headroom and the event quota.headroom when the peak would use more than alerts.quota_ratio of a quota (0.8 when alerts is null or alerts.quota_ratio is 0). Terraform grants roles/cloudquotas.viewer (read only) to the controller. See https://jobvm.dev/docs/quotas."
  type        = bool
  default     = true
}

# Read-only: the console shows the quota limits and the state of the quota
# requests, and the quota forecast reads the limits of the newer quotas.
# The controller cannot send a quota request (no
# cloudquotas.quotas.update). The operator sends requests with
# "jobvm quota request" and the operator's own credentials.
resource "google_project_iam_member" "console_quota_viewer" {
  count   = var.enable_console || var.quota_forecast ? 1 : 0
  project = var.project_id
  role    = "roles/cloudquotas.viewer"
  member  = "serviceAccount:${google_service_account.controller.email}"
}
