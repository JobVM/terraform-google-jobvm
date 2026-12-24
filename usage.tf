# --- Job usage metering ----------------------------------------------------------
#
# The controller counts the jobs that got a runner in each UTC month. The
# counts are in the state objects of the artifacts bucket (state/usage/).
# See https://jobvm.dev/docs/usage-metering. The meter needs no extra resource and no
# extra permission.

variable "job_limit_monthly" {
  description = "A soft job limit per UTC month (for example the job limit of your JobVM license). The controller logs one warning at 80% and one at 100%, and jobvm doctor shows a warning. It never blocks, delays or refuses a job. 0: no limit set; the controller still counts. See https://jobvm.dev/docs/usage-metering."
  type        = number
  default     = 0
  validation {
    condition     = var.job_limit_monthly >= 0 && floor(var.job_limit_monthly) == var.job_limit_monthly
    error_message = "job_limit_monthly must be 0 (no limit set) or a positive whole number."
  }
}

locals {
  # The controller env of this part (main.tf).
  usage_env = {
    JOBVM_JOB_LIMIT_MONTHLY = tostring(var.job_limit_monthly)
  }
}
