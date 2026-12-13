# The display names of the dashboards (a test of the onboarding steps
# found the problem). The default install keeps "JobVM: ". Another
# install has its name in the display name, so that two installs in one
# project do not give dashboards with the same names. An offline plan
# with mock providers:
# `tofu test` or `terraform test` in terraform/.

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

run "dashboard_names_default_install" {
  command = plan
  assert {
    condition     = jsondecode(google_monitoring_dashboard.jobvm["jobvm-fleet.json"].dashboard_json).displayName == "JobVM: fleet overview"
    error_message = "the default install must keep the display name JobVM: fleet overview"
  }
  assert {
    condition     = jsondecode(google_monitoring_dashboard.jobvm["jobvm-fleet.json"].dashboard_json).mosaicLayout != null
    error_message = "the dashboard JSON must keep its layout"
  }
}

run "dashboard_names_second_install" {
  command = plan
  variables {
    name = "jobvm-byo"
  }
  assert {
    condition = alltrue([for k, d in google_monitoring_dashboard.jobvm :
    startswith(jsondecode(d.dashboard_json).displayName, "JobVM (jobvm-byo): ")])
    error_message = "a second install must have its name in each dashboard display name"
  }
  assert {
    condition     = jsondecode(google_monitoring_dashboard.jobvm["jobvm-slo.json"].dashboard_json).displayName == "JobVM (jobvm-byo): SLOs"
    error_message = "the SLO dashboard of the install jobvm-byo must be JobVM (jobvm-byo): SLOs"
  }
}
