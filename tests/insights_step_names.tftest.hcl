# The opt-in step name collection setting (insights_step_names.tf):
# offline plan with mock providers.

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
  project_id              = "jobvm-fake-project"
  allowed_owners          = ["octo-org"]
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
}

run "insights_step_names_default_off" {
  command = plan

  assert {
    condition     = length(local.insights_step_names_env) == 0 && !contains(keys(local.vendortel_env), "JOBVM_INSIGHTS_STEP_NAMES")
    error_message = "insights_step_names must be off by default with no controller env entry."
  }
}

run "insights_step_names_on" {
  command = plan

  variables {
    insights_step_names = true
  }

  assert {
    condition     = local.vendortel_env["JOBVM_INSIGHTS_STEP_NAMES"] == "true"
    error_message = "insights_step_names = true with insights = true must set JOBVM_INSIGHTS_STEP_NAMES."
  }
}

run "insights_step_names_no_insights" {
  command = plan

  variables {
    insights            = false
    insights_step_names = true
  }

  expect_failures = [check.insights_step_names_needs]

  assert {
    condition     = length(local.insights_step_names_env) == 0 && !contains(keys(local.vendortel_env), "JOBVM_INSIGHTS_STEP_NAMES")
    error_message = "insights_step_names must stay off when insights is false."
  }
}
