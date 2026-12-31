# --- Managed egress proxy pair (egress = "managed_proxy") --------------------
# For customers who need fixed egress IPs. The module creates two Envoy VMs,
# one per zone, each with a static external IP, and an internal passthrough
# Network Load Balancer in front of them (modules/egress-proxy). The runner
# VMs have no external IP; they use the load balancer address as their HTTP
# proxy (metadata jobvm-http-proxy). Google APIs (the cache bucket) skip the
# proxy and use Private Google Access. See https://jobvm.dev/docs/egress.

variable "proxy_machine_type" {
  description = "Managed proxy pair (egress = managed_proxy): the machine type of the two proxy VMs (standard VMs, not spot)."
  type        = string
  default     = "e2-medium"
}

variable "proxy_zones" {
  description = "Managed proxy pair (egress = managed_proxy): two zones for the proxy VMs, one VM in each. Empty means the first two runner zones."
  type        = list(string)
  default     = []
  validation {
    condition     = length(var.proxy_zones) == 0 || length(var.proxy_zones) == 2
    error_message = "proxy_zones must be empty or have exactly two zones."
  }
}

variable "proxy_image" {
  description = "Managed proxy pair (egress = managed_proxy): the boot image of the proxy VMs (Ubuntu or Debian on x86_64; the startup script installs Envoy and otelcol-google)."
  type        = string
  default     = "projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-amd64"
}

variable "proxy_ports" {
  description = "Managed proxy pair (egress = managed_proxy): the destination ports that the proxy allows (HTTPS CONNECT and plain HTTP). Add a port when a job needs it, for example 8443."
  type        = list(number)
  default     = [80, 443]
  validation {
    condition     = alltrue([for p in var.proxy_ports : p >= 1 && p <= 65535 && floor(p) == p])
    error_message = "proxy_ports must contain whole numbers from 1 to 65535."
  }
}

variable "proxy_allowed_domains" {
  description = "Managed proxy pair (egress = managed_proxy): when not empty, the proxy allows only these domains and their subdomains, for example [\"github.com\", \"githubusercontent.com\", \"ghcr.io\"]. Empty allows all domains."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for d in var.proxy_allowed_domains : can(regex("^[a-z0-9_-]+(\\.[a-z0-9_-]+)*$", d))])
    error_message = "proxy_allowed_domains entries must be lower-case domain names (for example github.com)."
  }
}

variable "proxy_telemetry" {
  description = "Managed proxy pair (egress = managed_proxy): Envoy metrics, sampled traces and proxy host metrics through otelcol-google. \"gcp\": Cloud Monitoring and Cloud Trace. \"otlp\": vm_otlp_endpoint. \"off\": no telemetry."
  type        = string
  default     = "gcp"
}

variable "proxy_trace_percent" {
  description = "Managed proxy pair (egress = managed_proxy): the percent of proxied requests that make a trace span."
  type        = number
  default     = 1
  validation {
    condition     = var.proxy_trace_percent >= 0 && var.proxy_trace_percent <= 100
    error_message = "proxy_trace_percent must be 0 to 100."
  }
}

variable "proxy_access_log" {
  description = "Managed proxy pair (egress = managed_proxy): the per-request access log: \"off\", \"cloud_logging\" (Cloud Logging charges apply) or \"otlp\" (vm_otlp_endpoint)."
  type        = string
  default     = "off"
}

variable "proxy_access_log_percent" {
  description = "Managed proxy pair (egress = managed_proxy): the percent of requests in the access log (1 to 100)."
  type        = number
  default     = 100
  validation {
    condition     = var.proxy_access_log_percent >= 1 && var.proxy_access_log_percent <= 100
    error_message = "proxy_access_log_percent must be 1 to 100."
  }
}

variable "proxy_envoy_version" {
  description = "Managed proxy pair (egress = managed_proxy): the Envoy release on the proxy VMs. Set proxy_envoy_sha256 together with it."
  type        = string
  default     = "1.40.2"
}

variable "proxy_envoy_sha256" {
  description = "Managed proxy pair (egress = managed_proxy): the SHA-256 of envoy-VERSION-linux-x86_64 (checksums.txt.asc of the Envoy release)."
  type        = string
  default     = "1d64506e25c1844f146162ddb2ece7010fa4e784faddb40a079021491f1f03cc"
}

locals {
  managed_proxy = local.egress == "managed_proxy"
  proxy_zones   = length(var.proxy_zones) > 0 ? var.proxy_zones : slice(local.zones, 0, 2)
  runner_cidr   = local.create_network ? var.subnet_cidr : try(data.google_compute_subnetwork.existing[0].ip_cidr_range, "")
  # The proxy settings that the controller puts into the VM metadata.
  # Without an external IP, Google APIs go direct through Private Google
  # Access, not through the proxy.
  http_proxy = local.managed_proxy ? module.egress_proxy[0].proxy_url : var.http_proxy
  no_proxy   = local.managed_proxy ? join(",", compact([".googleapis.com", var.no_proxy])) : var.no_proxy
}

module "egress_proxy" {
  source             = "./modules/egress-proxy"
  count              = local.managed_proxy ? 1 : 0
  project_id         = var.project_id
  network_project    = local.create_network ? var.project_id : data.google_compute_subnetwork.existing[0].project
  region             = var.region
  zones              = local.proxy_zones
  name               = var.name
  network            = local.network
  subnetwork         = local.subnetwork
  client_ranges      = concat([local.runner_cidr], [for r in var.overflow_regions : local.overflow_cidrs[r]])
  global_access      = length(var.overflow_regions) > 0
  machine_type       = var.proxy_machine_type
  image              = var.proxy_image
  kms_key            = var.kms_key
  ports              = var.proxy_ports
  allowed_domains    = var.proxy_allowed_domains
  telemetry          = var.proxy_telemetry
  trace_percent      = var.proxy_trace_percent
  access_log         = var.proxy_access_log
  access_log_percent = var.proxy_access_log_percent
  otlp_endpoint      = var.vm_otlp_endpoint == null ? "" : var.vm_otlp_endpoint
  envoy_version      = var.proxy_envoy_version
  envoy_sha256       = var.proxy_envoy_sha256
  enable_iap_ssh     = var.enable_iap_ssh
  # eBPF gateway metrics (gateway_ebpf.tf, https://jobvm.dev/docs/ebpf "Gateways").
  ebpf       = local.gateway_ebpf_proxy ? local.gateway_ebpf : null
  depends_on = [google_project_service.apis]
}

output "egress_ips" {
  description = "The fixed egress IPs: of the proxy pair (egress = managed_proxy), or of the NAT VMs of all regions (egress = self_nat; with private_egress = self_nat, of the private=true jobs only). Add them to allow lists. Null for the other modes."
  value       = local.managed_proxy ? module.egress_proxy[0].egress_ips : (local.nat_vms ? flatten([for r in sort(keys(module.self_nat)) : module.self_nat[r].egress_ips]) : null)
}

output "proxy_url" {
  description = "Managed proxy pair (egress = managed_proxy): the proxy URL that the runners use. Null for the other modes."
  value       = local.managed_proxy ? module.egress_proxy[0].proxy_url : null
}
