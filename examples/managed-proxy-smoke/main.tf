# A smoke test of the managed egress proxy pair (modules/egress-proxy),
# without a full JobVM install (no controller, no GitHub webhook).
#
# It creates a VPC and a subnet, the proxy pair, and (with client = true)
# one test VM without an external IP. The test VM writes its results to the
# serial port:
#   FIRST_OK      the time from boot to the first proxied request
#   CHECK ...     proxied GitHub and GHCR, direct egress (must fail),
#                 GCS through Private Google Access, and the deny rules
#   LOAD ...      20 parallel downloads for 90 s (after metadata load=go)
#   FO ...        one proxied request every 0.5 s (after metadata failover=go)
#
#   terraform apply -var project_id=P                 # the proxy pair
#   terraform apply -var project_id=P -var client=true
#   gcloud compute instances get-serial-port-output NAME-client --zone ZONE
#   terraform destroy -var project_id=P

variable "project_id" {
  type = string
}

variable "name" {
  type    = string
  default = "jobvm-mp"
}

variable "region" {
  type    = string
  default = "us-central1"
}

variable "client" {
  type    = bool
  default = false
}

variable "failover_minutes" {
  type    = number
  default = 30
}

provider "google" {
  project = var.project_id
}

resource "google_compute_network" "this" {
  name                    = var.name
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "this" {
  name                     = "${var.name}-runners"
  region                   = var.region
  network                  = google_compute_network.this.id
  ip_cidr_range            = "10.96.0.0/20"
  private_ip_google_access = true
}

module "proxy" {
  source          = "../../modules/egress-proxy"
  project_id      = var.project_id
  network_project = var.project_id
  region          = var.region
  zones           = ["${var.region}-a", "${var.region}-b"]
  name            = var.name
  network         = google_compute_network.this.id
  subnetwork      = google_compute_subnetwork.this.id
  client_ranges   = [google_compute_subnetwork.this.ip_cidr_range]
  enable_iap_ssh  = true
}

resource "google_compute_instance" "client" {
  count        = var.client ? 1 : 0
  name         = "${var.name}-client"
  zone         = "${var.region}-c"
  machine_type = "e2-standard-4"
  boot_disk {
    initialize_params {
      image = "projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-amd64"
    }
  }
  network_interface {
    subnetwork = google_compute_subnetwork.this.id
  }
  metadata = {
    startup-script = templatefile("${path.module}/client.sh.tftpl", {
      proxy_url        = module.proxy.proxy_url
      failover_minutes = var.failover_minutes
    })
  }
  depends_on = [module.proxy]
}

output "proxy_url" {
  value = module.proxy.proxy_url
}

output "egress_ips" {
  value = module.proxy.egress_ips
}
