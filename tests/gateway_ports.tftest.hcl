# The port validation of the gateway modules (modules/egress-proxy and
# modules/self-nat). Each failure run gives a port that the VM uses
# already, and the plan must refuse it. An offline plan with mock
# providers: `tofu test` or `terraform test` in terraform/.

mock_provider "google-beta" {}

mock_provider "google" {}

variables {
  project_id      = "jobvm-fake-project"
  network_project = "jobvm-fake-project"
  region          = "europe-west1"
  zones           = ["europe-west1-b", "europe-west1-c"]
  name            = "jobvm-test"
  network         = "projects/jobvm-fake-project/global/networks/jobvm"
  subnetwork      = "projects/jobvm-fake-project/regions/europe-west1/subnetworks/jobvm"
  client_ranges   = ["10.0.0.0/20"]
}

run "proxy_default_ports" {
  command = plan
  module {
    source = "./modules/egress-proxy"
  }
}

run "proxy_listen_is_health" {
  command = plan
  module {
    source = "./modules/egress-proxy"
  }
  variables {
    listen_port = 3129
    health_port = 3129
  }
  expect_failures = [var.listen_port]
}

run "proxy_listen_is_envoy_admin" {
  command = plan
  module {
    source = "./modules/egress-proxy"
  }
  variables {
    listen_port = 9901
  }
  expect_failures = [var.listen_port]
}

run "proxy_listen_is_otelcol" {
  command = plan
  module {
    source = "./modules/egress-proxy"
  }
  variables {
    listen_port = 4317
  }
  expect_failures = [var.listen_port]
}

run "proxy_health_is_envoy_admin" {
  command = plan
  module {
    source = "./modules/egress-proxy"
  }
  variables {
    health_port = 9901
  }
  expect_failures = [var.health_port]
}

run "proxy_health_is_otelcol" {
  command = plan
  module {
    source = "./modules/egress-proxy"
  }
  variables {
    health_port = 4317
  }
  expect_failures = [var.health_port]
}

run "nat_default_port" {
  command = plan
  module {
    source = "./modules/self-nat"
  }
  variables {
    route_tags = ["jobvm-runner"]
  }
}

run "nat_health_is_otelcol" {
  command = plan
  module {
    source = "./modules/self-nat"
  }
  variables {
    route_tags  = ["jobvm-runner"]
    health_port = 4317
  }
  expect_failures = [var.health_port]
}
