# controller_extra_env (main.tf, variables.tf): extra env variables of
# the controller, and the names that the module refuses. An offline plan
# with mock providers: `tofu test` or `terraform test` in terraform/.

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

run "default_adds_nothing" {
  command = plan

  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_QUEUED_SCAN_REPOS"]) == 0
    error_message = "Without controller_extra_env, the module adds no extra env variable."
  }
}

run "extra_env_on_both_services" {
  command = plan
  variables {
    tasks_service = true
    controller_extra_env = {
      JOBVM_QUEUED_SCAN_REPOS = "20"
      JOBVM_QUOTA_AWARE       = "false"
    }
  }

  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_QUEUED_SCAN_REPOS"]) == "20"
    error_message = "The controller service gets each variable of controller_extra_env."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["tasks"].template[0].containers[0].env : e.value if e.name == "JOBVM_QUOTA_AWARE"]) == "false"
    error_message = "The tasks service gets each variable of controller_extra_env too."
  }
}

# No run for a name that the module sets: the postcondition on the
# service refuses it at apply time. The env blocks are a set, and in a plan
# the set has unknown values, so Terraform does not check the postcondition
# in a plan (OpenTofu does).

run "refuses_license_name" {
  command = plan
  variables {
    controller_extra_env = {
      JOBVM_LICENSE_ENFORCE = "false"
    }
  }
  expect_failures = [var.controller_extra_env]
}

run "refuses_secret_name" {
  command = plan
  variables {
    controller_extra_env = {
      MY_API_TOKEN = "x"
    }
  }
  expect_failures = [var.controller_extra_env]
}

run "refuses_bad_name" {
  command = plan
  variables {
    controller_extra_env = {
      "1BAD-NAME" = "x"
    }
  }
  expect_failures = [var.controller_extra_env]
}
