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
  description = "Unsafe I/O for package installs on each Linux VM job (https://jobvm.dev/docs/ebpf, \"Unsafe I/O\"). The agent sets the dpkg option force-unsafe-io. It also uses eatmydata for apt-get and dpkg when the image has eatmydata. The controller deletes the VM after the job. Thus a crash cannot leave a broken package database that a later job sees. The default is false. The label extras=unsafe-io turns it on for one job. The label extras=no-unsafe-io turns it off."
  type        = bool
  default     = false
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  unsafe_io_env = { JOBVM_UNSAFE_IO = tostring(var.unsafe_io) }
}
