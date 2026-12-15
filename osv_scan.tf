# --- OSV lookup of the job packages (opt-in) ----------------------------------
#
# The eBPF plugin writes a job-end inventory of each job to the profiles
# bucket (https://jobvm.dev/docs/ebpf "Job-end inventory"): the packages that the job got
# (npm, PyPI, Go, Maven, cargo, ...) with their versions. With
# osv_scan = true, the controller reads the inventories of the last day
# once a day, and sends the ecosystem, the name and the version of each
# package to https://api.osv.dev/v1/querybatch. The result (the IDs of the
# known vulnerabilities) goes to the events osv.scan and the optimizer
# rule vulnerable_package.
#
# Data that leaves the project: package names and versions. OSV is a
# public API that Google runs. The request has no repository, job, host or
# person name, but the name of a private package of your organization can
# be in it. Default false: with the default, only the license calls of
# the controller leave the project (https://jobvm.dev/docs/telemetry "OSV lookup").
#
# The controller service account gets roles/storage.objectViewer on the
# profiles bucket only when osv_scan is true. The VMs never call OSV.

variable "osv_scan" {
  description = "Opt-in. Once a day, the controller sends the package names and versions of the jobs of the last day to the OSV API of Google. The OSV API is public (https://api.osv.dev/v1/querybatch). The source is the job-end inventory in the profiles bucket. The controller writes the known vulnerabilities as events osv.scan and as optimizer findings (rule vulnerable_package). This sends package names out of the project. The controller service account gets read access to the profiles bucket. Needs ebpf_profiles_bucket. false (default): no call, and no package name leaves the project (https://jobvm.dev/docs/telemetry, \"OSV lookup\")."
  type        = bool
  default     = false
}

locals {
  osv_scan_on = var.osv_scan && local.ebpf_profiles_on
  # The controller env of this part (vendor_telemetry.tf).
  osv_scan_env = { JOBVM_OSV_SCAN = tostring(local.osv_scan_on) }
}

# The read of the profiles bucket is also for the test load
# (insights_tests.tf).
resource "google_storage_bucket_iam_member" "controller_profiles_read" {
  count  = local.osv_scan_on || local.insights_tests_on ? 1 : 0
  bucket = google_storage_bucket.profiles[0].name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.controller.email}"
}
