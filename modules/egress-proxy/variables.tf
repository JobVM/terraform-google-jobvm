variable "project_id" {
  description = "The project for the proxy VMs, the load balancer and the addresses."
  type        = string
}

variable "network_project" {
  description = "The project of the VPC network (the host project for Shared VPC). The firewall rules go here."
  type        = string
}

variable "region" {
  description = "The region of the proxy VMs."
  type        = string
}

variable "zones" {
  description = "Exactly two zones: one proxy VM in each."
  type        = list(string)
  validation {
    condition     = length(var.zones) == 2
    error_message = "zones must have exactly two zones."
  }
}

variable "name" {
  description = "A prefix for all resources."
  type        = string
}

variable "network" {
  description = "The VPC network (self link or ID)."
  type        = string
}

variable "subnetwork" {
  description = "The subnet for the proxy VMs and the load balancer address (self link or ID). Usually the runner subnet."
  type        = string
}

variable "client_ranges" {
  description = "The source IP ranges that may use the proxy (the runner subnet)."
  type        = list(string)
}

variable "global_access" {
  description = "Allow clients in other regions to reach the load balancer (runner VMs in overflow regions)."
  type        = bool
  default     = false
}

variable "machine_type" {
  description = "The machine type of the proxy VMs."
  type        = string
  default     = "e2-medium"
}

variable "image" {
  description = "The boot image of the proxy VMs. The startup script needs apt (Ubuntu or Debian)."
  type        = string
  default     = "projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-amd64"
}

variable "ports" {
  description = "The destination ports that the proxy allows, for CONNECT (HTTPS) and for plain HTTP."
  type        = list(number)
  default     = [80, 443]
  validation {
    condition     = alltrue([for p in var.ports : p >= 1 && p <= 65535 && floor(p) == p])
    error_message = "ports must contain whole numbers from 1 to 65535."
  }
}

variable "allowed_domains" {
  description = "When not empty, the proxy allows only these domains and their subdomains, for example [\"github.com\", \"ghcr.io\"]. Empty allows all domains."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for d in var.allowed_domains : can(regex("^[a-z0-9_-]+(\\.[a-z0-9_-]+)*$", d))])
    error_message = "allowed_domains entries must be lower-case domain names (for example github.com)."
  }
}

variable "envoy_version" {
  description = "The Envoy release (a GitHub release binary). Change envoy_sha256 together with it."
  type        = string
  default     = "1.40.2"
}

variable "envoy_sha256" {
  description = "The SHA-256 of envoy-VERSION-linux-x86_64 (from checksums.txt.asc of the release)."
  type        = string
  default     = "1d64506e25c1844f146162ddb2ece7010fa4e784faddb40a079021491f1f03cc"
}

variable "telemetry" {
  description = "Envoy metrics, sampled traces and host metrics through otelcol-google: \"gcp\" (telemetry.googleapis.com), \"otlp\" (otlp_endpoint) or \"off\"."
  type        = string
  default     = "gcp"
  validation {
    condition     = contains(["gcp", "otlp", "off"], var.telemetry)
    error_message = "telemetry must be gcp, otlp or off."
  }
}

variable "trace_percent" {
  description = "The percent of proxied requests (CONNECT tunnels) that make a trace span."
  type        = number
  default     = 1
}

variable "access_log" {
  description = "The per-request access log: \"off\", \"cloud_logging\" (telemetry.googleapis.com; Cloud Logging charges apply) or \"otlp\" (otlp_endpoint)."
  type        = string
  default     = "off"
  validation {
    condition     = contains(["off", "cloud_logging", "otlp"], var.access_log)
    error_message = "access_log must be off, cloud_logging or otlp."
  }
}

variable "access_log_percent" {
  description = "The percent of requests in the access log (1 to 100)."
  type        = number
  default     = 100
  validation {
    condition     = var.access_log_percent >= 1 && var.access_log_percent <= 100
    error_message = "access_log_percent must be 1 to 100."
  }
}

variable "otlp_endpoint" {
  description = "The OTLP/HTTP base URL for telemetry or access_log \"otlp\", for example http://10.0.0.5:4318."
  type        = string
  default     = ""
}

variable "otelcol_version" {
  description = "The otelcol-google package version (the same as the runner image)."
  type        = string
  default     = "0.165.1"
}

variable "enable_iap_ssh" {
  description = "Allow SSH to the proxy VMs through IAP."
  type        = bool
  default     = false
}

variable "listen_port" {
  description = "The proxy port. It must not be health_port, 9901 (the Envoy admin port) or 4317 (the local otelcol port)."
  type        = number
  default     = 3128
  validation {
    condition     = var.listen_port != var.health_port
    error_message = "listen_port must not be health_port. Envoy cannot listen twice on the same port."
  }
  validation {
    condition     = !contains([9901, 4317], var.listen_port)
    error_message = "listen_port must not be 9901 (the Envoy admin port) or 4317 (the local otelcol port)."
  }
}

variable "health_port" {
  description = "The port of the health endpoint (GET /healthz) for the load balancer and autohealing. It must not be listen_port, 9901 (the Envoy admin port) or 4317 (the local otelcol port)."
  type        = number
  default     = 3129
  validation {
    condition     = !contains([9901, 4317], var.health_port)
    error_message = "health_port must not be 9901 (the Envoy admin port) or 4317 (the local otelcol port)."
  }
}

variable "ebpf" {
  description = "eBPF gateway metrics (jobvm-ebpf -mode=gateway -gateway-kind=proxy, https://jobvm.dev/docs/ebpf \"Gateways\"). Null: off. On: the proxy VMs download the binary from url (gs://BUCKET/OBJECT; the proxy service account needs read access) and send the metrics to the local collector. Needs telemetry not off."
  type = object({
    url              = string
    sha256           = optional(string, "")
    top_destinations = optional(number, 25)
    top_sources      = optional(number, 50)
    args             = optional(string, "")
  })
  default = null
  validation {
    condition     = var.ebpf == null || try(startswith(var.ebpf.url, "gs://"), false)
    error_message = "ebpf.url must start with gs://."
  }
}

variable "kms_key" {
  description = "Cloud KMS key of the boot disks (CMEK). Null: the Google default encryption."
  type        = string
  default     = null
}
