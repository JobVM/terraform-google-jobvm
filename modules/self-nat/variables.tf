variable "project_id" {
  description = "The project for the NAT VMs, the load balancer and the addresses."
  type        = string
}

variable "network_project" {
  description = "The project of the VPC network (the host project for Shared VPC). The routes, the firewall rules and the DNS zones go here."
  type        = string
}

variable "region" {
  description = "The region of the NAT VMs. The runner VMs of this region use them."
  type        = string
}

variable "zones" {
  description = "The zones of the NAT VMs: one NAT VM in each zone. Use two zones or more for high availability."
  type        = list(string)
  validation {
    condition     = length(var.zones) >= 1 && length(distinct(var.zones)) == length(var.zones)
    error_message = "zones must have one zone or more, each zone once."
  }
}

variable "name" {
  description = "A prefix for all resources, for example jobvm-nat-us-central1. The module adds -0, -1, ... for each NAT VM."
  type        = string
  validation {
    # The longest resource name is the route <name>-restricted-googleapis
    # (22 more characters). A GCE name has 63 characters at most.
    condition     = length(var.name) <= 41
    error_message = "name has more than 41 characters: the route name <name>-restricted-googleapis has 63 characters at most. The JobVM module makes name as <JobVM name>-nat-<region>; use a shorter JobVM name."
  }
}

variable "network" {
  description = "The VPC network (self link or ID)."
  type        = string
}

variable "subnetwork" {
  description = "The subnet for the NAT VMs and the load balancer address (self link or ID). Usually the runner subnet of the region."
  type        = string
}

variable "client_ranges" {
  description = "The source IP ranges that the NAT VMs translate (the runner subnet of the region)."
  type        = list(string)
  validation {
    condition     = alltrue([for r in var.client_ranges : can(cidrhost(r, 0))])
    error_message = "client_ranges entries must be valid CIDR blocks."
  }
}

variable "route_tags" {
  description = "The network tags of the runner VMs that use this NAT. The default route 0.0.0.0/0 and the Google API routes apply only to VMs with one of these tags. Use a tag per region: a route applies in all regions of the VPC."
  type        = list(string)
  validation {
    condition     = length(var.route_tags) > 0
    error_message = "route_tags must not be empty: an untagged default route would send all VMs of the VPC through the NAT VMs, the NAT VMs too."
  }
}

variable "next_hop" {
  description = "How the runner VMs reach the NAT VMs: \"ilb\" (an internal passthrough Network Load Balancer is the next hop of one route; its health check removes a failed NAT VM in about 6 s) or \"ecmp\" (one route per NAT VM, same priority; no load balancer cost, but a NAT VM that runs and does not forward still gets traffic until autohealing recreates it)."
  type        = string
  default     = "ilb"
  validation {
    condition     = contains(["ilb", "ecmp"], var.next_hop)
    error_message = "next_hop must be ilb or ecmp."
  }
}

variable "route_priority" {
  description = "The priority of the default route through the NAT VMs. It must be lower (more preferred) than the default internet route (1000)."
  type        = number
  default     = 900
}

variable "google_api_route_priority" {
  description = "The priority of the routes to private.googleapis.com (199.36.153.8/30) and restricted.googleapis.com (199.36.153.4/30) through the default internet gateway."
  type        = number
  default     = 800
}

variable "private_google_dns" {
  description = "Make Cloud DNS private zones for googleapis.com, pkg.dev and gcr.io in the network. They resolve to private.googleapis.com (199.36.153.8/30), so Google API traffic goes through the default internet gateway (Private Google Access), not through the NAT VMs. The zones apply to all VMs of the network. Set it in one module only for one network."
  type        = bool
  default     = false
}

variable "global_access" {
  description = "next_hop = ilb: allow the load balancer next hop for VMs in other regions. Not needed when each region has its own NAT VMs and route tag."
  type        = bool
  default     = false
}

variable "machine_type" {
  description = "The machine type of the NAT VMs (standard VMs, never spot). e2-medium sends up to 2 Gbps per VM."
  type        = string
  default     = "e2-medium"
}

variable "image" {
  description = "The boot image of the NAT VMs. The startup script needs Debian 12 (apt, systemd, python3)."
  type        = string
  default     = "projects/debian-cloud/global/images/family/debian-12"
}

variable "conntrack_max" {
  description = "The size of the connection tracking table (net.netfilter.nf_conntrack_max) on each NAT VM. One entry uses about 320 bytes."
  type        = number
  default     = 262144
}

variable "health_port" {
  description = "The port of the local health endpoint (GET /healthz) for the load balancer and autohealing. It must not be 4317 (the local otelcol port of the eBPF gateway metrics)."
  type        = number
  default     = 8008
  validation {
    condition     = var.health_port >= 1 && var.health_port <= 65535 && var.health_port != 4317
    error_message = "health_port must be 1 to 65535 and must not be 4317 (the local otelcol port of the eBPF gateway metrics)."
  }
}

variable "enable_iap_ssh" {
  description = "Allow SSH to the NAT VMs through IAP (35.235.240.0/20). There is never SSH from the internet."
  type        = bool
  default     = false
}

variable "labels" {
  description = "Labels on the NAT VMs."
  type        = map(string)
  default     = {}
}

variable "ebpf" {
  description = "eBPF gateway metrics (jobvm-ebpf -mode=gateway, https://jobvm.dev/docs/ebpf \"Gateways\"). Null: off, and the NAT VMs have no service account. On: the NAT VMs get service_account, download the binary from url (gs://BUCKET/OBJECT), and run otelcol-google, which sends the metrics to Google Cloud (telemetry \"gcp\") or to otlp_endpoint (\"otlp\")."
  type = object({
    url              = string
    service_account  = string
    sha256           = optional(string, "")
    top_destinations = optional(number, 25)
    top_sources      = optional(number, 50)
    args             = optional(string, "")
    telemetry        = optional(string, "gcp")
    otlp_endpoint    = optional(string, "")
    otelcol_version  = optional(string, "0.165.1")
  })
  default = null
  validation {
    condition = var.ebpf == null || try(
      contains(["gcp", "otlp"], var.ebpf.telemetry) &&
      can(regex("^gs://[^/]+/.+$", var.ebpf.url)) &&
      can(regex("^([0-9a-f]{64})?$", var.ebpf.sha256)) &&
      can(regex("^[-A-Za-z0-9=,./: ]*$", var.ebpf.args)) &&
      can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.ebpf.otelcol_version)),
      false
    )
    error_message = "ebpf.telemetry must be gcp or otlp, ebpf.url must be gs://BUCKET/OBJECT, ebpf.sha256 must be empty or 64 lower-case hex characters, ebpf.args may have only letters, digits, spaces and - = , . / :, and ebpf.otelcol_version must be X.Y.Z."
  }
}

variable "kms_key" {
  description = "Cloud KMS key of the boot disks (CMEK). Null: the Google default encryption."
  type        = string
  default     = null
}
