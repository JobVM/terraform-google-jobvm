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

# dashboards_update = true: the key of each dashboard has the hash of its
# JSON, so that a module version with other panels creates the dashboard
# again. The default (false) keeps the file name as the key: an existing
# install keeps its dashboards and the console edits.
run "dashboard_update_keys" {
  command = plan
  variables {
    dashboards_update = true
  }
  assert {
    condition     = length(google_monitoring_dashboard.jobvm) == 8 && alltrue([for k, d in google_monitoring_dashboard.jobvm : can(regex("^jobvm-[a-z]+\\.json@[0-9a-f]{12}$", k))])
    error_message = "with dashboards_update = true, each key must be FILE@HASH"
  }
  assert {
    condition     = google_monitoring_dashboard.jobvm["jobvm-latency.json@${substr(sha256(local.dashboard_json["jobvm-latency.json"]), 0, 12)}"].dashboard_json == local.dashboard_json["jobvm-latency.json"]
    error_message = "the key hash must be the hash of the dashboard JSON"
  }
}

# The queue causes: a panel for the cap waits and one for the quota skips.
run "dashboard_queue_cause_panels" {
  command = plan
  assert {
    condition = alltrue([for m in ["jobvm_cap_waits_total{jobvm_install=\"jobvm\"}", "jobvm_quota_skips_total{jobvm_install=\"jobvm\"}"] :
      anytrue([for t in jsondecode(google_monitoring_dashboard.jobvm["jobvm-latency.json"].dashboard_json).mosaicLayout.tiles :
    strcontains(t.widget.xyChart.dataSets[0].timeSeriesQuery.prometheusQuery, m)])])
    error_message = "the latency dashboard must have the cap waits and the quota skips of this install"
  }
}
