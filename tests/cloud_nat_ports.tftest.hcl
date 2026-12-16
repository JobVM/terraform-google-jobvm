# The port settings of the Cloud NAT gateways (egress = "nat"): the home
# region (main.tf) and the overflow regions (overflow.tf). A closed
# connection holds its NAT port for tcp_time_wait_timeout_sec. The
# provider default (120 s) gives a VM 4 times fewer new connections to one
# destination than 30 s.
# An offline plan with mock providers.

mock_provider "google-beta" {}

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      name   = "projects/jobvm-fake-project/serviceAccounts/jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      email  = "jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      member = "serviceAccount:jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    }
  }
  mock_data "google_project" {
    defaults = {
      number = "123456789012"
    }
  }
}

mock_provider "random" {}
mock_provider "time" {}

mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code = 404
    }
  }
}

mock_provider "http" {
  alias = "published"
  mock_data "http" {
    defaults = {
      status_code = 200
    }
  }
}

variables {
  project_id     = "jobvm-fake-project"
  allowed_owners = ["octo-org"]
  # A module release has a digest (scripts/module-release.sh).
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
}

run "nat_ports" {
  command = plan

  variables {
    egress           = "nat"
    overflow_regions = ["us-east1"]
  }

  assert {
    condition     = length(google_compute_router_nat.this) == 1 && length(google_compute_router_nat.overflow) == 1
    error_message = "egress = nat makes one gateway in the home region and one in each overflow region."
  }
  assert {
    condition     = google_compute_router_nat.this[0].tcp_time_wait_timeout_sec == 30 && google_compute_router_nat.overflow["us-east1"].tcp_time_wait_timeout_sec == 30
    error_message = "A closed connection holds its NAT port for 30 s, not the provider default of 120 s."
  }
  assert {
    condition     = google_compute_router_nat.this[0].min_ports_per_vm == 1024 && google_compute_router_nat.overflow["us-east1"].min_ports_per_vm == 1024
    error_message = "Each VM gets 1024 NAT ports in each region."
  }
  assert {
    condition     = google_compute_router_nat.this[0].enable_dynamic_port_allocation == false && google_compute_router_nat.overflow["us-east1"].enable_dynamic_port_allocation == false
    error_message = "Static port allocation in each region (dynamic allocation drops the first connections of a new VM)."
  }
}

run "external_ip_no_nat" {
  command = plan

  assert {
    condition     = length(google_compute_router_nat.this) == 0 && length(google_compute_router_nat.overflow) == 0
    error_message = "The default egress (external_ip) makes no Cloud NAT gateway."
  }
}
