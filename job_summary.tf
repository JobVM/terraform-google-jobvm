# --- Job summary at the job end ----------------------------------------------
#
# At the end of each Linux VM job, the job-completed hook of the agent
# prints a short summary into the job log and the job summary: the
# machine, the job time, CPU and memory, disk and network bytes, the
# heaviest steps, OOM kills, the estimated cost and one right-sizing hint.
# Default true. The label extras=no-summary turns
# it off for one job.

variable "job_summary" {
  description = "The job summary at the end of each Linux VM job. The job-completed hook prints the machine, the job time, CPU p50/p95/peak, the memory peak, disk and network bytes, the 3 heaviest steps, OOM kills, the estimated cost and one right-sizing hint into the job log and the GitHub job summary. The default is true. The label extras=no-summary turns it off for one job."
  type        = bool
  default     = true
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  job_summary_env = { JOBVM_JOB_SUMMARY = tostring(var.job_summary) }
}
