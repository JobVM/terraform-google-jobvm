# A value of var.alerts out of its range is an error (the validation
# of the variable in monitoring.tf), not a policy that turns off.
# An offline plan with mock providers: `tofu test` or `terraform test`
# in terraform/.
# The test files alerts_off.tftest.hcl, alerts_off_2.tftest.hcl and
# alerts_invalid.tftest.hcl share these mocks and variables. They are
# 3 files so that scripts/tftest-parallel.sh runs them at the same time.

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
  alerts                  = {}
  canary                  = { enabled = true, repo = "octo-org/canary" }
}

# Before, a negative value turned the policy off with no error.
run "alerts_invalid_negative_github_budget_skips" {
  command = plan

  variables {
    alerts = { github_budget_skips = -1 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_fraction_github_budget_skips" {
  command = plan

  variables {
    alerts = { github_budget_skips = 2.5 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_negative" {
  command = plan

  variables {
    alerts = { no_capacity_count = -1 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_fraction_count" {
  command = plan

  variables {
    alerts = { no_webhook_hours = 1.5 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_ratio_above_1" {
  command = plan

  variables {
    alerts = { zombie_ratio = 1.5 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_negative_seconds" {
  command = plan

  variables {
    alerts = { task_delay_seconds = -5 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_bucket" {
  command = plan

  variables {
    alerts = { queue_start_p95_seconds = 100 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_target_1" {
  command = plan

  variables {
    alerts = { infra_success_target = 1 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_queue_target_0" {
  command = plan

  variables {
    alerts = { queue_start_target = 0 }
  }

  expect_failures = [var.alerts]
}

run "alerts_invalid_empty_classes" {
  command = plan

  variables {
    alerts = { infra_failure_classes = "" }
  }

  expect_failures = [var.alerts]
}
