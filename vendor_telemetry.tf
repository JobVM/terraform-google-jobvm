# --- eBPF plugin defaults and vendor telemetry --------------------------------
#
# The eBPF job plugin runs on each Linux VM job by default (https://jobvm.dev/docs/ebpf).
# The labels extras=no-ebpf and extras=no-telemetry turn it off for one job.
# The cost of the defaults is in https://jobvm.dev/docs/telemetry-cost.
#
# Vendor telemetry: once a day the controller sends one summary with counts
# and one random install ID (no names, no logs, no IP addresses, no costs)
# to the JobVM telemetry server (license.jobvm.dev). See https://jobvm.dev/docs/telemetry
# for each field. Turn it off with vendor_telemetry = false.
# telemetry = "off" (monitoring.tf) also turns it off.

variable "ebpf_default" {
  description = "Run the eBPF job plugin (process tree spans, network and tool metrics; https://jobvm.dev/docs/ebpf) on each Linux VM job. The labels extras=no-ebpf and extras=no-telemetry turn it off for one job; extras=ebpf turns it on when this is false. Windows and serverless jobs never run it."
  type        = bool
  default     = true
}

variable "ebpf_max_spans" {
  description = "The most eBPF process spans of one job (the plugin flag -max-spans). The cap limits the Cloud Trace cost of a job with many processes. 0 sends no process spans. See https://jobvm.dev/docs/telemetry-cost."
  type        = number
  default     = 2000
  validation {
    condition     = var.ebpf_max_spans >= 0 && var.ebpf_max_spans <= 20000
    error_message = "ebpf_max_spans must be 0 to 20000."
  }
}

variable "ebpf_flush_seconds" {
  description = "The export interval of the eBPF plugin in seconds (the plugin flag -flush-interval). Each export writes one sample for each eBPF metric series, so a longer interval costs less in Cloud Monitoring. See https://jobvm.dev/docs/telemetry-cost."
  type        = number
  default     = 30
  validation {
    condition     = var.ebpf_flush_seconds >= 5 && var.ebpf_flush_seconds <= 600
    error_message = "ebpf_flush_seconds must be 5 to 600."
  }
}

variable "ebpf_argv" {
  description = "The process arguments in the eBPF spans (the plugin flag -argv): redacted (known secret forms hidden), none (only the program name; use it for a shared trace backend) or full. See https://jobvm.dev/docs/ebpf."
  type        = string
  default     = "redacted"
  validation {
    condition     = contains(["redacted", "none", "full"], var.ebpf_argv)
    error_message = "ebpf_argv must be redacted, none or full."
  }
}

variable "ebpf_metric_hosts" {
  description = "The host label of the eBPF network metrics jobvm.ebpf.network.io and jobvm.ebpf.network.connections (the plugin flag -metric-hosts; https://jobvm.dev/docs/ebpf \"Output\"). group (default): the label jobvm.dest_group, one of 8 destination groups (github, docker-registry, package-registry, gcp-metadata, gcs, cloud-api, other-public, private). raw: the raw server.address and dns.name, as before 2026-11-28; raw needs job images with a plugin from 2026-11-28 or later. The flow file net.jsonl.gz in the profiles bucket keeps the raw names in both modes."
  type        = string
  default     = "group"
  validation {
    condition     = contains(["group", "raw"], var.ebpf_metric_hosts)
    error_message = "ebpf_metric_hosts must be group or raw."
  }
}

variable "ebpf_max_net_series" {
  description = "The most eBPF network metric series of one job (the plugin flag -max-net-series; https://jobvm.dev/docs/ebpf \"Output\"). One series is one attribute set without the direction and the state. The series after the cap go to the series \"other\", and jobvm.ebpf.network.series.dropped counts them. A value other than 200 needs job images with a plugin from 2026-11-28 or later."
  type        = number
  default     = 200
  validation {
    condition     = var.ebpf_max_net_series >= 1 && var.ebpf_max_net_series <= 20000 && floor(var.ebpf_max_net_series) == var.ebpf_max_net_series
    error_message = "ebpf_max_net_series must be a whole number from 1 to 20000."
  }
}

variable "vendor_telemetry" {
  description = "Send one daily summary with counts, VM start times and one random install ID to the JobVM telemetry server (https://jobvm.dev/docs/telemetry lists each field). false: the controller sends no telemetry. jobvm telemetry show prints the next payload."
  type        = bool
  default     = true
}

variable "vendor_telemetry_url" {
  description = "The endpoint of the daily vendor telemetry summary. Change it only for a test server."
  type        = string
  default     = "https://license.jobvm.dev/v1/telemetry"
  validation {
    condition     = can(regex("^(https://|http://(localhost|127\\.0\\.0\\.1|\\[::1\\])(:[0-9]+)?(/|$))", var.vendor_telemetry_url))
    error_message = "vendor_telemetry_url must be an https URL. http is allowed only for localhost (a test server)."
  }
}

variable "telemetry_share_hosts" {
  description = "Opt-in, for design partners. When true, the daily summary says share_hosts = true. It can also have the full list of outbound host names with byte counts, largest first, cut to 16 KiB. false (default): no share_hosts and no host names (https://jobvm.dev/docs/telemetry)."
  type        = bool
  default     = false
}

variable "vendor_crash_reports" {
  description = "Opt-in: the daily summary can have the stacks of panics that the controller recovered (function names, file paths and line numbers only; no values, no messages). false (default): no crash reports. vendor_telemetry = false also turns them off (https://jobvm.dev/docs/telemetry)."
  type        = bool
  default     = false
}

locals {
  # The controller env of this part (main.tf).
  vendortel_env = merge(local.agent_delivery_env, local.ebpf_profiling_env, local.egress_baseline_env, local.unsafe_io_env, local.obi_env, local.job_summary_env, local.debug_pause_env, local.osv_scan_env, local.build_records_env, local.insights_tests_env, local.insights_findings_env, local.insights_step_names_env, local.optimizer_source_env, local.optimizer_prs_env, local.runtime_attestation_env, local.cache_prewarm_env, local.console_actions_env, local.console_database_env, {
    JOBVM_VENDOR_CRASH_REPORTS  = tostring(var.vendor_crash_reports)
    JOBVM_EBPF_DEFAULT          = tostring(var.ebpf_default)
    JOBVM_EBPF_MAX_SPANS        = tostring(var.ebpf_max_spans)
    JOBVM_EBPF_FLUSH_SECONDS    = tostring(var.ebpf_flush_seconds)
    JOBVM_EBPF_ARGV             = var.ebpf_argv
    JOBVM_EBPF_METRIC_HOSTS     = var.ebpf_metric_hosts
    JOBVM_EBPF_MAX_NET_SERIES   = tostring(var.ebpf_max_net_series)
    JOBVM_VENDOR_TELEMETRY      = tostring(var.vendor_telemetry)
    JOBVM_VENDOR_TELEMETRY_URL  = var.vendor_telemetry_url
    JOBVM_TELEMETRY_SHARE_HOSTS = tostring(var.telemetry_share_hosts)
  })
}
