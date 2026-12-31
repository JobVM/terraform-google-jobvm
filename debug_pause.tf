# --- Pause on failure (label key debug=) --------------------------------------
#
# A job with the label key debug= keeps its VM after a failed step, for
# SSH through IAP. The pause needs the SSH rule of
# enable_ssh_label (main.tf, firewall rule NAME-ssh-label). Without it,
# the job log tells that the label is ignored. debug_max_minutes is the
# install limit of a pause, also after "jobvm-debug extend". The hard
# limit in the controller is 60 minutes. The job log of a public
# repository is public, so a job of a public repository gets no pause,
# unless debug_public_repos is true.

variable "debug_max_minutes" {
  description = "The longest pause on failure of the label key debug=, in minutes, also after jobvm-debug extend. From 1 to 60. The pause works only with enable_ssh_label = true. A held VM counts in max_vms and costs the price of the VM."
  type        = number
  default     = 60
  validation {
    condition     = var.debug_max_minutes >= 1 && var.debug_max_minutes <= 60 && floor(var.debug_max_minutes) == var.debug_max_minutes
    error_message = "debug_max_minutes must be a whole number from 1 to 60."
  }
}

variable "debug_public_repos" {
  description = "Allow the pause on failure of the label key debug= for a job of a public repository. The job log of a public repository is public. With true, the log has the SSH command with the VM name and the zone, but not the project ID. Default false: the controller refuses the pause, and the job log tells why."
  type        = bool
  default     = false
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  debug_pause_env = {
    JOBVM_SSH_LABEL          = tostring(var.enable_ssh_label)
    JOBVM_DEBUG_MAX_MINUTES  = tostring(var.debug_max_minutes)
    JOBVM_DEBUG_PUBLIC_REPOS = tostring(var.debug_public_repos)
  }
}
