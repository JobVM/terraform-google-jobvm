# The URL rule of vendor_telemetry_url: https, or http only for a
# loopback host (a test server). It is the rule of license_server_url.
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

run "telemetry_url_https" {
  command = plan
  variables {
    vendor_telemetry_url = "https://telemetry.example.com/v1/telemetry"
  }
}

run "telemetry_url_http_localhost" {
  command = plan
  variables {
    vendor_telemetry_url = "http://localhost:8787/v1/telemetry"
  }
}

run "telemetry_url_http_refused" {
  command = plan
  variables {
    vendor_telemetry_url = "http://telemetry.example.com/v1/telemetry"
  }
  expect_failures = [var.vendor_telemetry_url]
}

run "telemetry_url_localhost_suffix_refused" {
  command = plan
  variables {
    vendor_telemetry_url = "http://localhost.example.com/v1/telemetry"
  }
  expect_failures = [var.vendor_telemetry_url]
}
