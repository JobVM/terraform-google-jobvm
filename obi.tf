# --- OpenTelemetry eBPF Instrumentation (OBI) ---------------------------------
#
# OBI makes spans and RED metrics (rate, errors, duration) of the HTTP,
# HTTP/2, gRPC, SQL, Redis and Kafka calls of the services that a job
# starts, without a change in the job code. It is opt-in.
# The label extras=obi turns it on for one job; obi_default = true turns it
# on for each Linux VM job, and extras=no-obi turns it off for one job.
# OBI sends to the job OTLP endpoint of the VM collector, so it needs
# vm_collector = "jobvm" and job_otlp = true. The JobVM images have the
# binary (an image build step installs it).

variable "obi_default" {
  description = "OpenTelemetry eBPF Instrumentation (OBI) on each Linux VM job: spans and RED metrics of the HTTP, gRPC, SQL, Redis and Kafka calls of the job services, with routes and no bodies, headers or query strings. Needs vm_collector = \"jobvm\" and job_otlp = true. The default is false. The label extras=obi turns it on for one job. The label extras=no-obi turns it off."
  type        = bool
  default     = false
}

variable "obi_trace_ratio" {
  description = "The share of the OBI traces that a VM keeps: 1 (default) keeps all traces, 0.1 keeps one trace in ten. The RED metrics count all requests. The job byte limit of the VM collector (8 MiB of traces) applies too."
  type        = number
  default     = 1
  validation {
    condition     = var.obi_trace_ratio >= 0 && var.obi_trace_ratio <= 1
    error_message = "obi_trace_ratio must be from 0 to 1."
  }
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  obi_env = {
    JOBVM_OBI_DEFAULT     = tostring(var.obi_default)
    JOBVM_OBI_TRACE_RATIO = tostring(var.obi_trace_ratio)
  }
}

# The checks that the variable validations cannot do.
resource "terraform_data" "obi_checks" {
  lifecycle {
    precondition {
      condition     = !var.obi_default || (var.vm_collector == "jobvm" && var.job_otlp && var.vm_telemetry != "off")
      error_message = "obi_default = true needs vm_collector = \"jobvm\", job_otlp = true and vm_telemetry not \"off\": OBI sends to the job OTLP endpoint of the VM collector."
    }
  }
}
