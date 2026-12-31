# Each alert policy turns off alone: a number field of var.alerts set
# to 0, or a bool field set to false (monitoring.tf, slo.tf). A field set
# to null gets its default value, so null does not turn a policy off.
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

run "alerts_off_quota_ratio" {
  command = plan

  variables {
    alerts = { quota_ratio = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.quota) == 0
    error_message = "quota_ratio = 0 must turn off the policy quota"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "quota_ratio = 0 must not turn off another policy"
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_QUOTA_FORECAST_THRESHOLD"]) == "0.8"
    error_message = "with the quota alert off, the quota forecast keeps the default threshold 0.8"
  }
}

run "alerts_off_advice_age_seconds" {
  command = plan

  variables {
    alerts = { advice_age_seconds = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.advice_age) == 0
    error_message = "advice_age_seconds = 0 must turn off the policy advice_age"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "advice_age_seconds = 0 must not turn off another policy"
  }
}

run "alerts_off_image_age_days" {
  command = plan

  variables {
    alerts = { image_age_days = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.image_age) == 0
    error_message = "image_age_days = 0 must turn off the policy image_age"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "image_age_days = 0 must not turn off another policy"
  }
}

run "alerts_off_license" {
  command = plan

  variables {
    alerts = { license = false }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.license) == 0 && length(google_monitoring_alert_policy.license_events) == 0
    error_message = "license = false must turn off the policies license and license_events"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "license = false must not turn off another policy"
  }
}

run "alerts_off_canary_failure_minutes" {
  command = plan

  variables {
    alerts = { canary_failure_minutes = 0 }
  }

  assert {
    condition     = [for c in google_monitoring_alert_policy.canary[0].conditions : c.display_name] == ["canary start p95 over 1 h > 180 s"]
    error_message = "canary_failure_minutes = 0 must keep only the canary start condition"
  }
}

run "alerts_off_canary_start_seconds" {
  command = plan

  variables {
    alerts = { canary_start_seconds = 0 }
  }

  assert {
    condition     = [for c in google_monitoring_alert_policy.canary[0].conditions : c.display_name] == ["no canary started in 60 min; or no successful canary in 30 min"]
    error_message = "canary_start_seconds = 0 must keep only the canary failure conditions"
  }
}

run "alerts_off_canary_both" {
  command = plan

  variables {
    alerts = { canary_failure_minutes = 0, canary_start_seconds = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.canary) == 0
    error_message = "canary_failure_minutes = 0 and canary_start_seconds = 0 must turn off the canary policy"
  }
}

run "alerts_off_launch_brake" {
  command = plan

  variables {
    alerts = { launch_brake = false }
  }

  assert {
    condition     = [for c in google_monitoring_alert_policy.provisioning[0].conditions : c.display_name] == ["jobs with no runner after all retries in 1 h"]
    error_message = "launch_brake = false must keep only the provisioning failure condition"
  }
}

run "alerts_off_provision_failures" {
  command = plan

  variables {
    alerts = { provision_failures = false }
  }

  assert {
    condition     = [for c in google_monitoring_alert_policy.provisioning[0].conditions : c.display_name] == ["launch brake on"]
    error_message = "provision_failures = false must keep only the launch brake condition"
  }
}

run "alerts_off_provisioning_both" {
  command = plan

  variables {
    alerts = { launch_brake = false, provision_failures = false }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.provisioning) == 0
    error_message = "launch_brake = false and provision_failures = false must turn off the provisioning policy"
  }
}

run "alerts_off_github_budget_skips" {
  command = plan

  variables {
    alerts = { github_budget_skips = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.github_budget) == 0
    error_message = "github_budget_skips = 0 must turn off the GitHub budget policy"
  }
  assert {
    condition     = length(google_monitoring_alert_policy.no_capacity) == 1
    error_message = "github_budget_skips = 0 must keep the other policies"
  }
}
