# --- License lease ------------------------------------------------------------------
#
# The controller keeps a rolling license lease in the state bucket
# (state/license/) and asks the license server for a new lease once a day.
# The license never refuses a job. Without a valid lease and with
# license_enforce = true, the install runs in degraded mode: at most 2
# runners at the same time (all runtimes together). See
# https://jobvm.dev/docs/license.
# The refresh needs HTTPS egress from the controller (Cloud Run has it).

variable "license_id" {
  description = "Your JobVM license ID (for example lic_0123456789abcdef01234567). It is the credential of the lease refresh: keep it secret, like a token. The refresh sends it to the license server. Empty: the license ID of the stored lease; an install with no lease and no license ID runs in degraded mode after the first-install grace. See https://jobvm.dev/docs/license."
  type        = string
  default     = ""
  sensitive   = true
}

variable "license_refresh" {
  description = "Ask the license server for a new lease once a day (POST license_server_url). false: an air-gapped install; install a long lease with jobvm license install FILE. See https://jobvm.dev/docs/license."
  type        = bool
  default     = true
}

# TODO(license-live): set the default of license_enforce to true when the
# license server and Stripe are live (operator decision 2026-11-26). Change
# at the same time the default of the controller and the default of
# jobvm init, then make the jobvm init knobs list again.
variable "license_enforce" {
  description = "Apply degraded mode (at most 2 runners at the same time) without a valid lease. false (the default until 2027-02-12): only warnings in the doctor and the logs, no runner cap. See https://jobvm.dev/docs/license."
  type        = bool
  default     = false
}

variable "license_server_url" {
  description = "The lease refresh endpoint of the license server. Change it only for a test server."
  type        = string
  default     = "https://license.jobvm.dev/v1/lease"
  validation {
    condition     = can(regex("^(https://|http://(localhost|127\\.0\\.0\\.1|\\[::1\\])(:[0-9]+)?(/|$))", var.license_server_url))
    error_message = "license_server_url must be an https URL. The refresh sends the license ID; http is allowed only for localhost (a test server)."
  }
}

locals {
  # The controller env of this part (main.tf).
  # The license ID is sensitive. It is not in this map: the env block
  # JOBVM_LICENSE_ID in main.tf sets it, so that the keys of this map do
  # not depend on a sensitive value.
  license_env = {
    JOBVM_LICENSE_REFRESH    = tostring(var.license_refresh)
    JOBVM_LICENSE_SERVER_URL = var.license_server_url
    JOBVM_LICENSE_ENFORCE    = tostring(var.license_enforce)
  }
}
