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

run "alerts_default_all_on" {
  command = plan

  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "alerts = {} must give each alert policy"
  }
  assert {
    condition     = length(google_monitoring_slo.queue_start) == 1
    error_message = "alerts = {} must give the job start SLO"
  }
  assert {
    condition     = google_monitoring_alert_policy.canary[0].conditions[0].display_name == "canary start p95 over 1 h > 180 s; or no canary started in 60 min; or no successful canary in 30 min" && google_monitoring_alert_policy.provisioning[0].conditions[0].display_name == "jobs with no runner after all retries in 1 h; or launch brake on"
    error_message = "alerts = {} must give all the canary and provisioning rules"
  }
  assert {
    # Cloud Monitoring refuses a policy with more than one PromQL
    # condition (measured on 2026-12-14).
    condition = alltrue([for p in concat(
      google_monitoring_alert_policy.no_capacity, google_monitoring_alert_policy.launch_errors,
      google_monitoring_alert_policy.spend_check_errors, google_monitoring_alert_policy.no_webhook,
      google_monitoring_alert_policy.queue_start, google_monitoring_alert_policy.infra_failures,
      google_monitoring_alert_policy.zombies, google_monitoring_alert_policy.task_delay,
      google_monitoring_alert_policy.quota, google_monitoring_alert_policy.advice_age,
      google_monitoring_alert_policy.image_age, google_monitoring_alert_policy.license,
      google_monitoring_alert_policy.license_events, google_monitoring_alert_policy.canary,
      google_monitoring_alert_policy.provisioning, google_monitoring_alert_policy.github_budget,
    ) : length(p.conditions) == 1])
    error_message = "each PromQL alert policy must have exactly one condition"
  }
  assert {
    condition     = length(time_sleep.alert_metrics) == 1 && time_sleep.alert_metrics[0].create_duration == "60s"
    error_message = "alerts = {} must give the wait for the alert metrics"
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_QUOTA_FORECAST_THRESHOLD"]) == "0.8"
    error_message = "the quota forecast threshold must be alerts.quota_ratio (0.8)"
  }
}

run "alerts_null_all_off" {
  command = plan

  variables {
    alerts = null
  }

  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 0])
    error_message = "alerts = null must give no alert policy"
  }
}

# The trap of optional(type, default): null is the default value, so the
# policy stays on.
run "alerts_field_null_is_default" {
  command = plan

  variables {
    alerts = { quota_ratio = null }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.quota) == 1
    error_message = "quota_ratio = null gets the default 0.8, so the quota policy stays on"
  }
}

run "alerts_off_no_capacity_count" {
  command = plan

  variables {
    alerts = { no_capacity_count = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.no_capacity) == 0
    error_message = "no_capacity_count = 0 must turn off the policy no_capacity"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "no_capacity_count = 0 must not turn off another policy"
  }
}

run "alerts_off_launch_error_ratio" {
  command = plan

  variables {
    alerts = { launch_error_ratio = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.launch_errors) == 0
    error_message = "launch_error_ratio = 0 must turn off the policy launch_errors"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "launch_error_ratio = 0 must not turn off another policy"
  }
}

run "alerts_off_spend_check_errors" {
  command = plan

  variables {
    alerts = { spend_check_errors = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.spend_check_errors) == 0
    error_message = "spend_check_errors = 0 must turn off the policy spend_check_errors"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "spend_check_errors = 0 must not turn off another policy"
  }
}

run "alerts_off_no_webhook_hours" {
  command = plan

  variables {
    alerts = { no_webhook_hours = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.no_webhook) == 0
    error_message = "no_webhook_hours = 0 must turn off the policy no_webhook"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "no_webhook_hours = 0 must not turn off another policy"
  }
}

run "alerts_off_queue_start_p95_seconds" {
  command = plan

  variables {
    alerts = { queue_start_p95_seconds = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.queue_start) == 0
    error_message = "queue_start_p95_seconds = 0 must turn off the policy queue_start"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "queue_start_p95_seconds = 0 must not turn off another policy"
  }
  assert {
    condition     = length(google_monitoring_alert_policy.queue_start_burn) == 0 && length(google_monitoring_slo.queue_start) == 0
    error_message = "queue_start_p95_seconds = 0 must also turn off the SLO and its burn rate policy"
  }
}

run "alerts_off_infra_success_target" {
  command = plan

  variables {
    alerts = { infra_success_target = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.infra_failures) == 0
    error_message = "infra_success_target = 0 must turn off the policy infra_failures"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "infra_success_target = 0 must not turn off another policy"
  }
}

run "alerts_off_zombie_ratio" {
  command = plan

  variables {
    alerts = { zombie_ratio = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.zombies) == 0
    error_message = "zombie_ratio = 0 must turn off the policy zombies"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.task_delay), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "zombie_ratio = 0 must not turn off another policy"
  }
}

run "alerts_off_task_delay_seconds" {
  command = plan

  variables {
    alerts = { task_delay_seconds = 0 }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.task_delay) == 0
    error_message = "task_delay_seconds = 0 must turn off the policy task_delay"
  }
  assert {
    condition     = alltrue([for n in [length(google_monitoring_alert_policy.no_capacity), length(google_monitoring_alert_policy.launch_errors), length(google_monitoring_alert_policy.spend_check_errors), length(google_monitoring_alert_policy.no_webhook), length(google_monitoring_alert_policy.queue_start), length(google_monitoring_alert_policy.queue_start_burn), length(google_monitoring_alert_policy.infra_failures), length(google_monitoring_alert_policy.zombies), length(google_monitoring_alert_policy.quota), length(google_monitoring_alert_policy.advice_age), length(google_monitoring_alert_policy.image_age), length(google_monitoring_alert_policy.license), length(google_monitoring_alert_policy.license_events), length(google_monitoring_alert_policy.canary), length(google_monitoring_alert_policy.provisioning)] : n == 1])
    error_message = "task_delay_seconds = 0 must not turn off another policy"
  }
}
