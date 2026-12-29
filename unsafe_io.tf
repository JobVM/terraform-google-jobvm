# --- Unsafe I/O for package installs ------------------------------------------
#
# A runner VM lives for one job, and the controller deletes it after the
# job. A package manager makes each file durable (fsync), and the VM does
# not need that. With unsafe_io = true, the agent sets the dpkg option
# force-unsafe-io and runs apt-get and dpkg through eatmydata when the
# image has it (https://jobvm.dev/docs/ebpf "Unsafe I/O"). Default false (opt-in). The
# label extras=unsafe-io turns it on for one job; extras=no-unsafe-io
# turns it off for one job.

variable "unsafe_io" {
  description = "Use dpkg force-unsafe-io (and eatmydata when installed) on ephemeral Linux VMs. Safe across jobs because VMs are deleted after each job. Default false; override with extras=unsafe-io or extras=no-unsafe-io. https://jobvm.dev/docs/ebpf."
  type        = bool
  default     = false
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  unsafe_io_env = { JOBVM_UNSAFE_IO = tostring(var.unsafe_io) }
}
