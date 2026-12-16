# --- eBPF metrics on the egress gateway VMs ------------------------------------
# jobvm-ebpf -mode=gateway on the self_nat NAT VMs and on the managed_proxy
# proxy VMs: bytes and TCP connections per runner and per destination,
# SYN retransmits (lost replies), conntrack fill and failures, and dropped
# runner packets. See https://jobvm.dev/docs/ebpf, "Gateways". The VMs download the binary
# from the artifacts bucket (jobvm-ebpf/VERSION/jobvm-ebpf-linux-amd64) and
# send OTLP to a local collector. The egress mode "proxy" (your own proxy)
# has no JobVM VM; https://jobvm.dev/docs/ebpf tells how to run the plugin there.

variable "gateway_ebpf" {
  description = "eBPF network metrics on the egress gateway VMs (https://jobvm.dev/docs/ebpf, \"Gateways\"). Null: on for the self_nat NAT VMs when vm_telemetry is not off. Null is also on for the managed_proxy VMs when vm_telemetry and proxy_telemetry are not off. true: on for the NAT VMs, and on for the proxy VMs unless proxy_telemetry is off. false: off for both. With vm_telemetry = \"both\", the NAT VMs send to Google Cloud only. The VMs download jobvm-ebpf-linux-amd64 from gs://ARTIFACTS/jobvm-ebpf/VERSION/. A release controller (release_base_url) copies it there from the release. Without it, the gateway works without the metrics."
  type        = bool
  default     = null
}

variable "gateway_ebpf_version" {
  description = "The version folder of the jobvm-ebpf binary in the artifacts bucket (jobvm-ebpf/VERSION/jobvm-ebpf-linux-amd64). Empty: jobvm_version."
  type        = string
  default     = ""
}

variable "gateway_ebpf_sha256" {
  description = "The SHA-256 of jobvm-ebpf-linux-amd64. Empty: no check (the bucket is private to the install)."
  type        = string
  default     = ""
}

variable "gateway_ebpf_top_destinations" {
  description = "The most destination series per gateway VM. The traffic of the other destinations goes to the series \"other\". Each destination series has about 7 time series."
  type        = number
  default     = 25
  validation {
    condition     = var.gateway_ebpf_top_destinations >= 1 && var.gateway_ebpf_top_destinations <= 500
    error_message = "gateway_ebpf_top_destinations must be 1 to 500."
  }
}

variable "gateway_ebpf_top_sources" {
  description = "The most runner VM series (by internal IP) per gateway VM. The other runners go to the series \"other\"."
  type        = number
  default     = 50
  validation {
    condition     = var.gateway_ebpf_top_sources >= 1 && var.gateway_ebpf_top_sources <= 1000
    error_message = "gateway_ebpf_top_sources must be 1 to 1000."
  }
}

variable "gateway_ebpf_args" {
  description = "Extra flags for jobvm-ebpf -mode=gateway on the gateway VMs, for example \"-dns=false\" or \"-flush-interval=30s\"."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^[-A-Za-z0-9=,./: ]*$", var.gateway_ebpf_args))
    error_message = "gateway_ebpf_args may have only letters, digits, spaces and - = , . / :."
  }
}

locals {
  gateway_ebpf_nat   = local.nat_vms && coalesce(var.gateway_ebpf, var.vm_telemetry != "off")
  gateway_ebpf_proxy = local.managed_proxy && var.proxy_telemetry != "off" && coalesce(var.gateway_ebpf, var.vm_telemetry != "off")
  # The NAT VMs have no collector of their own: they get otelcol-google
  # with the VM telemetry target. "both" sends to Google Cloud only.
  gateway_nat_telemetry = var.vm_telemetry == "otlp" ? "otlp" : "gcp"
  gateway_ebpf_object   = "jobvm-ebpf/${local.gateway_ebpf_ver}/jobvm-ebpf-linux-amd64"
  gateway_ebpf_ver      = var.gateway_ebpf_version != "" ? var.gateway_ebpf_version : var.jobvm_version
  # The controller copies the binary of its own release into the bucket
  # when the object is missing (bundlemirror.go, release_base_url). The
  # release manifest of the controller has only its own version, so a
  # different gateway_ebpf_version gets no copy.
  gateway_ebpf_env = (local.gateway_ebpf_nat || local.gateway_ebpf_proxy) && var.release_base_url != "" && local.gateway_ebpf_ver == var.jobvm_version ? {
    JOBVM_GATEWAY_EBPF_BINARY = "gs://${google_storage_bucket.artifacts.name}/${local.gateway_ebpf_object}"
  } : {}
  gateway_ebpf = {
    url              = "gs://${google_storage_bucket.artifacts.name}/${local.gateway_ebpf_object}"
    sha256           = var.gateway_ebpf_sha256
    top_destinations = var.gateway_ebpf_top_destinations
    top_sources      = var.gateway_ebpf_top_sources
    args             = var.gateway_ebpf_args
  }
}

# The identity of the NAT VMs when the plugin is on. Before, the NAT VMs
# had no service account. It may only write metrics and read the plugin
# binary. A runner cannot reach the metadata server of a NAT VM: the NAT
# VM forwards no traffic to 169.254.0.0/16, and it drops new connections
# from the runners to itself.
resource "google_service_account" "gateway" {
  count        = local.gateway_ebpf_nat ? 1 : 0
  project      = var.project_id
  account_id   = "${var.name}-gateway"
  display_name = "JobVM NAT VMs (gateway eBPF metrics)"
}

resource "google_project_iam_member" "gateway_metrics" {
  count   = local.gateway_ebpf_nat && local.gateway_nat_telemetry == "gcp" ? 1 : 0
  project = var.project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.gateway[0].email}"
}

# Read access to the jobvm-ebpf/ folder of the artifacts bucket only.
resource "google_storage_bucket_iam_member" "gateway_ebpf" {
  for_each = merge(
    local.gateway_ebpf_nat ? { nat = google_service_account.gateway[0].email } : {},
    local.gateway_ebpf_proxy ? { proxy = module.egress_proxy[0].service_account } : {},
  )
  bucket = google_storage_bucket.artifacts.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${each.value}"
  condition {
    title      = "jobvm-ebpf-only"
    expression = "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.artifacts.name}/objects/jobvm-ebpf/\")"
  }
}

output "gateway_ebpf" {
  description = "eBPF metrics on the gateway VMs: the binary object that the VMs download, and where the plugin is on. Null when it is off."
  value = local.gateway_ebpf_nat || local.gateway_ebpf_proxy ? {
    object = "gs://${google_storage_bucket.artifacts.name}/${local.gateway_ebpf_object}"
    nat    = local.gateway_ebpf_nat
    proxy  = local.gateway_ebpf_proxy
  } : null
}
