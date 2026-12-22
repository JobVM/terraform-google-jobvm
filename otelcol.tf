# --- VM collector: jobvm-otelcol (opt-in) and VM logs -------------------------
#
# The collector on each runner VM. "google" is otelcol-google from the
# JobVM image (the default). "jobvm" is the JobVM build (otelcol/): a
# smaller binary with journald, file log, Docker and Datadog support.
# See https://jobvm.dev/docs/otelcol. The other telemetry variables are in monitoring.tf.

variable "vm_collector" {
  description = "The OpenTelemetry Collector on the runner VMs (vm_telemetry not off): \"google\" (otelcol-google from the JobVM image) or \"jobvm\" (jobvm-otelcol; the VM downloads it from the artifacts bucket when the image does not have it)."
  type        = string
  default     = "google"
  validation {
    condition     = contains(["google", "jobvm"], var.vm_collector)
    error_message = "vm_collector must be google or jobvm."
  }
}

variable "vm_otelcol_version" {
  description = "The version folder of the jobvm-otelcol bundle in the artifacts bucket (jobvm-otelcol/VERSION/), for vm_collector = \"jobvm\". Empty: jobvm_version. Set it only for a test bundle."
  type        = string
  default     = ""
}

variable "vm_otelcol_flavor" {
  description = "The jobvm-otelcol build: \"default\" or \"datadog\" (adds the Datadog exporter; a larger binary). vm_datadog needs \"datadog\"."
  type        = string
  default     = "default"
  validation {
    condition     = contains(["default", "datadog"], var.vm_otelcol_flavor)
    error_message = "vm_otelcol_flavor must be default or datadog."
  }
}

variable "vm_logs" {
  description = "VM logs (agent, runner, cache, eBPF events) through the VM collector: \"off\" (default; Cloud Logging bills by the byte), \"cloud_logging\" (needs vm_telemetry gcp or both) or \"otlp\" (to vm_otlp_endpoint; needs otlp or both)."
  type        = string
  default     = "off"
  validation {
    condition     = contains(["off", "cloud_logging", "otlp"], var.vm_logs)
    error_message = "vm_logs must be off, cloud_logging or otlp."
  }
}

variable "vm_logs_severity" {
  description = "The lowest severity of the VM logs: debug, info, warn or error."
  type        = string
  default     = "warn"
  validation {
    condition     = contains(["debug", "info", "warn", "error"], var.vm_logs_severity)
    error_message = "vm_logs_severity must be debug, info, warn or error."
  }
}

variable "vm_logs_max_mib" {
  description = "The log limit of one VM in MiB, for vm_collector = \"jobvm\". The collector drops the logs after the limit. otelcol-google has no limit."
  type        = number
  default     = 1
  validation {
    condition     = var.vm_logs_max_mib >= 0
    error_message = "vm_logs_max_mib must be 0 or more."
  }
}

variable "job_otlp" {
  description = "An OTLP endpoint for the job code on each VM, for vm_collector = \"jobvm\" (no effect otherwise): the runner .env gets OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318. The collector sends the job traces and metrics with the VM telemetry (limit 8 MiB each for one VM). Job logs follow vm_logs. Off in strict isolation."
  type        = bool
  default     = true
}

variable "vm_otlp_headers_secret" {
  description = "The ID of a Secret Manager secret in the project with the OTLP headers for vm_otlp_endpoint, in the OTEL_EXPORTER_OTLP_HEADERS format (for example Authorization=Basic%20abc). vm_collector = \"jobvm\" only. The VMs read it at boot."
  type        = string
  default     = ""
}

variable "vm_datadog" {
  description = "Also export the VM telemetry to Datadog: the site (for example datadoghq.eu) and the ID of a Secret Manager secret with the API key. Needs vm_collector = \"jobvm\" and vm_otelcol_flavor = \"datadog\"."
  type = object({
    site           = string
    api_key_secret = string
  })
  default = null
}

locals {
  otelcol_version = var.vm_otelcol_version != "" ? var.vm_otelcol_version : var.jobvm_version
  otelcol_on      = var.vm_telemetry != "off" && var.vm_collector == "jobvm"
  otelcol_bundle  = "gs://${google_storage_bucket.artifacts.name}/jobvm-otelcol/${local.otelcol_version}/${var.vm_otelcol_flavor == "default" ? "jobvm-otelcol" : "jobvm-otelcol-${var.vm_otelcol_flavor}"}-{arch}.tar.gz"
  otelcol_secrets = local.otelcol_on ? toset(compact([
    var.vm_otlp_headers_secret,
    try(var.vm_datadog.api_key_secret, ""),
  ])) : toset([])
  # The controller environment (main.tf). The controller copies these
  # values to the VM metadata (https://jobvm.dev/docs/otelcol). Secrets go by name only.
  otelcol_env = merge(
    {
      JOBVM_VM_COLLECTOR      = var.vm_collector
      JOBVM_VM_LOGS           = var.vm_logs
      JOBVM_VM_LOGS_SEVERITY  = var.vm_logs_severity
      JOBVM_VM_LOGS_MAX_BYTES = tostring(floor(var.vm_logs_max_mib * 1048576))
      JOBVM_JOB_OTLP          = tostring(var.job_otlp)
    },
    local.otelcol_on ? { JOBVM_VM_OTELCOL_BUNDLE = local.otelcol_bundle } : {},
    local.otelcol_on && var.vm_otlp_headers_secret != "" ? {
      JOBVM_VM_OTLP_HEADERS_SECRET = "projects/${var.project_id}/secrets/${var.vm_otlp_headers_secret}/versions/latest"
    } : {},
    local.otelcol_on && var.vm_datadog != null ? {
      JOBVM_VM_DATADOG_SITE   = var.vm_datadog.site
      JOBVM_VM_DATADOG_SECRET = "projects/${var.project_id}/secrets/${var.vm_datadog.api_key_secret}/versions/latest"
    } : {},
  )
}

# The checks that the variable validations cannot do.
resource "terraform_data" "otelcol_checks" {
  lifecycle {
    precondition {
      condition     = var.vm_logs != "cloud_logging" || contains(["gcp", "both"], var.vm_telemetry)
      error_message = "vm_logs = \"cloud_logging\" needs vm_telemetry = \"gcp\" or \"both\"."
    }
    precondition {
      condition     = var.vm_logs != "otlp" || contains(["otlp", "both"], var.vm_telemetry)
      error_message = "vm_logs = \"otlp\" needs vm_telemetry = \"otlp\" or \"both\"."
    }
    precondition {
      condition     = var.vm_datadog == null || (var.vm_collector == "jobvm" && var.vm_otelcol_flavor == "datadog")
      error_message = "vm_datadog needs vm_collector = \"jobvm\" and vm_otelcol_flavor = \"datadog\"."
    }
    precondition {
      condition     = var.vm_otlp_headers_secret == "" || var.vm_collector == "jobvm"
      error_message = "vm_otlp_headers_secret needs vm_collector = \"jobvm\"."
    }
  }
}

# The VMs read the headers and the API key at boot with the runner
# identity. In standard isolation job code has this identity too and can
# read the secrets. Use isolation = "strict" when this is a problem.
resource "google_secret_manager_secret_iam_member" "runner_otelcol" {
  for_each  = local.otelcol_secrets
  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.runner.email}"
}
