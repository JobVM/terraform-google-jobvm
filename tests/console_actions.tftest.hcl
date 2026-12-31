# The actions of the console (console_actions.tf): off by default, and with no
# environment entry when they are off. An offline plan with mock providers.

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

run "console_actions_default" {
  command = plan

  variables {
    enable_console = true
  }
  assert {
    condition     = !contains(keys(local.vendortel_env), "JOBVM_CONSOLE_ACTIONS")
    error_message = "The default is off, with no new environment entry."
  }
}

run "console_actions_no_console" {
  command = plan

  variables {
    console_actions = true
  }
  assert {
    condition     = !contains(keys(local.vendortel_env), "JOBVM_CONSOLE_ACTIONS")
    error_message = "No console: no action."
  }
}

run "console_actions_on" {
  command = plan

  variables {
    enable_console  = true
    console_actions = true
  }
  assert {
    condition     = local.vendortel_env["JOBVM_CONSOLE_ACTIONS"] == "true"
    error_message = "console_actions = true turns the actions on."
  }
}
