# --- Cloud Profiler for the controller (opt-in) ------------------------------
#
# controller_profiler = true starts the Cloud Profiler agent in the
# controller (CPU and heap profiles of the Go process). Default false.
# The cost and the overhead are in https://jobvm.dev/docs/observability ("Cloud Profiler").

variable "controller_profiler" {
  description = "Opt-in: run the Cloud Profiler agent in the controller (CPU and heap profiles; service name jobvm-controller). The controller service account gets roles/cloudprofiler.agent. false (default): no profiler and no role (https://jobvm.dev/docs/observability)."
  type        = bool
  default     = false
}

resource "google_project_iam_member" "controller_profiler" {
  count   = var.controller_profiler ? 1 : 0
  project = var.project_id
  role    = "roles/cloudprofiler.agent"
  member  = "serviceAccount:${google_service_account.controller.email}"
}

locals {
  # The controller env of this part (main.tf).
  profiler_env = var.controller_profiler ? { JOBVM_PROFILER = "true" } : {}
}
