# The host label and the series cap of the eBPF network metrics
# (ebpf_metric_hosts, ebpf_max_net_series; https://jobvm.dev/docs/ebpf "Host label and
# series cap of the network metrics"). The controller gets them as
# JOBVM_EBPF_METRIC_HOSTS and JOBVM_EBPF_MAX_NET_SERIES.
# An offline plan with mock providers: `tofu test` or `terraform test` in
# terraform/.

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

run "metric_hosts_default" {
  command = plan
  assert {
    condition     = local.vendortel_env["JOBVM_EBPF_METRIC_HOSTS"] == "group" && local.vendortel_env["JOBVM_EBPF_MAX_NET_SERIES"] == "200"
    error_message = "The defaults must be group and 200."
  }
}

run "metric_hosts_raw" {
  command = plan
  variables {
    ebpf_metric_hosts   = "raw"
    ebpf_max_net_series = 1000
  }
  assert {
    condition     = local.vendortel_env["JOBVM_EBPF_METRIC_HOSTS"] == "raw" && local.vendortel_env["JOBVM_EBPF_MAX_NET_SERIES"] == "1000"
    error_message = "raw and 1000 must go to the controller env."
  }
}

run "metric_hosts_bad" {
  command = plan
  variables {
    ebpf_metric_hosts = "names"
  }
  expect_failures = [var.ebpf_metric_hosts]
}

run "max_net_series_bad" {
  command = plan
  variables {
    ebpf_max_net_series = 0
  }
  expect_failures = [var.ebpf_max_net_series]
}
