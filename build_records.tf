# --- Build records of the build tools -----------------------------------------
#
# The part "build" of the job profile (ebpf_profiling, on by default) reads
# the records that the build tools write with no change of a flag: the
# Ninja log, the Bazel trace profile, go test -json files, Turborepo run
# summaries, BuildKit build records, and the sccache and ccache counters
# (https://jobvm.dev/docs/ebpf "Build records").
#
# The switches below change a setting of a build tool, so that it writes a
# record that it does not write by default. All are off by default. Turn
# one on only after a measurement of its cost on your builds:
#
#   gradle  an init script with a task listener (time and cache result of
#           each task)
#   bazel   build --build_event_json_file in /etc/bazel.bazelrc (cache
#           counts with the miss reasons, test targets)
#   turbo   TURBO_RUN_SUMMARY=true (a run summary for each turbo run)
#   go      GOFLAGS=-debug-actiongraph (time of each package; the flag is
#           not documented by Go)
#
# The label extras=build-<tool> turns one switch on for one job;
# extras=no-build-<tool> turns it off for one job. A switch needs the
# eBPF plugin and the part "build".

variable "build_records" {
  description = "Build record switches enabled per job: gradle, bazel, turbo, and go (uses undocumented GOFLAGS=-debug-actiongraph). Default: none (no build tool settings changed). Override per job with extras=build-<tool> or extras=no-build-<tool>. See https://jobvm.dev/docs/ebpf."
  type        = list(string)
  default     = []
  nullable    = false
  validation {
    condition     = alltrue([for t in var.build_records : contains(["gradle", "bazel", "turbo", "go"], t)])
    error_message = "build_records can only have gradle, bazel, turbo and go."
  }
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  build_records_env = { JOBVM_BUILD_RECORDS = length(var.build_records) > 0 ? join(",", distinct(var.build_records)) : "none" }
}
