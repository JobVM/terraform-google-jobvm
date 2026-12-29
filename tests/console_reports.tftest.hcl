# The facts for the console page Open alerts and the secret of the weekly
# report (console_reports.tf). An offline plan with mock providers.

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

run "console_off" {
  command = plan

  variables {
    alerts = {}
  }

  assert {
    condition = local.alert_policies == sort([for name, n in {
      no_capacity        = length(google_monitoring_alert_policy.no_capacity)
      launch_errors      = length(google_monitoring_alert_policy.launch_errors)
      spend_check_errors = length(google_monitoring_alert_policy.spend_check_errors)
      no_webhook         = length(google_monitoring_alert_policy.no_webhook)
      queue_start        = length(google_monitoring_alert_policy.queue_start)
      queue_start_burn   = length(google_monitoring_alert_policy.queue_start_burn)
      infra_failures     = length(google_monitoring_alert_policy.infra_failures)
      zombies            = length(google_monitoring_alert_policy.zombies)
      task_delay         = length(google_monitoring_alert_policy.task_delay)
      quota              = length(google_monitoring_alert_policy.quota)
      advice_age         = length(google_monitoring_alert_policy.advice_age)
      image_age          = length(google_monitoring_alert_policy.image_age)
      license            = length(google_monitoring_alert_policy.license)
      license_events     = length(google_monitoring_alert_policy.license_events)
      canary             = length(google_monitoring_alert_policy.canary)
      provisioning       = length(google_monitoring_alert_policy.provisioning)
      github_budget      = length(google_monitoring_alert_policy.github_budget)
      seal_rotation      = length(google_monitoring_alert_policy.seal_rotation)
      egress_email       = length(google_monitoring_alert_policy.egress_email)
    } : name if n > 0])
    error_message = "local.alert_policies is not the list of the policies that exist"
  }

  assert {
    condition     = length(local.console_reports_env) == 0
    error_message = "with no console, the controller must get no new variable"
  }
}

run "no_policies" {
  command = plan

  variables {
    enable_console = true
  }

  assert {
    condition = local.alert_policies == sort([for name, n in {
      no_capacity        = length(google_monitoring_alert_policy.no_capacity)
      launch_errors      = length(google_monitoring_alert_policy.launch_errors)
      spend_check_errors = length(google_monitoring_alert_policy.spend_check_errors)
      no_webhook         = length(google_monitoring_alert_policy.no_webhook)
      queue_start        = length(google_monitoring_alert_policy.queue_start)
      queue_start_burn   = length(google_monitoring_alert_policy.queue_start_burn)
      infra_failures     = length(google_monitoring_alert_policy.infra_failures)
      zombies            = length(google_monitoring_alert_policy.zombies)
      task_delay         = length(google_monitoring_alert_policy.task_delay)
      quota              = length(google_monitoring_alert_policy.quota)
      advice_age         = length(google_monitoring_alert_policy.advice_age)
      image_age          = length(google_monitoring_alert_policy.image_age)
      license            = length(google_monitoring_alert_policy.license)
      license_events     = length(google_monitoring_alert_policy.license_events)
      canary             = length(google_monitoring_alert_policy.canary)
      provisioning       = length(google_monitoring_alert_policy.provisioning)
      github_budget      = length(google_monitoring_alert_policy.github_budget)
      seal_rotation      = length(google_monitoring_alert_policy.seal_rotation)
      egress_email       = length(google_monitoring_alert_policy.egress_email)
    } : name if n > 0])
    error_message = "local.alert_policies is not the list of the policies that exist"
  }

  assert {
    condition     = jsonencode(local.console_reports_env) == jsonencode({ JOBVM_ALERT_FACTS = "{\"channels\":0,\"limits\":null,\"policies\":[]}" })
    error_message = "the default install must have no policy, no channel and no webhook secret"
  }
}

run "all_policies" {
  command = plan

  variables {
    enable_console           = true
    alerts                   = {}
    canary                   = { enabled = true, repo = "octo-org/canary" }
    capacity_advice          = true
    serverless_runners       = true
    serverless_seal_rotation = true
    egress_baseline          = { enabled = true, alerts = true }
    egress_alert_email       = "security@example.com"
    alert_emails             = ["oncall@example.com"]
    alert_slack              = { channel_name = "#ci", auth_token = "fake-token" }

    alert_notification_channels  = ["projects/jobvm-fake-project/notificationChannels/1"]
    weekly_report_webhook_secret = "weekly-webhook"
  }

  assert {
    condition = local.alert_policies == sort([for name, n in {
      no_capacity        = length(google_monitoring_alert_policy.no_capacity)
      launch_errors      = length(google_monitoring_alert_policy.launch_errors)
      spend_check_errors = length(google_monitoring_alert_policy.spend_check_errors)
      no_webhook         = length(google_monitoring_alert_policy.no_webhook)
      queue_start        = length(google_monitoring_alert_policy.queue_start)
      queue_start_burn   = length(google_monitoring_alert_policy.queue_start_burn)
      infra_failures     = length(google_monitoring_alert_policy.infra_failures)
      zombies            = length(google_monitoring_alert_policy.zombies)
      task_delay         = length(google_monitoring_alert_policy.task_delay)
      quota              = length(google_monitoring_alert_policy.quota)
      advice_age         = length(google_monitoring_alert_policy.advice_age)
      image_age          = length(google_monitoring_alert_policy.image_age)
      license            = length(google_monitoring_alert_policy.license)
      license_events     = length(google_monitoring_alert_policy.license_events)
      canary             = length(google_monitoring_alert_policy.canary)
      provisioning       = length(google_monitoring_alert_policy.provisioning)
      github_budget      = length(google_monitoring_alert_policy.github_budget)
      seal_rotation      = length(google_monitoring_alert_policy.seal_rotation)
      egress_email       = length(google_monitoring_alert_policy.egress_email)
    } : name if n > 0])
    error_message = "local.alert_policies is not the list of the policies that exist"
  }

  assert {
    condition     = length(local.alert_policies) == 19 && jsondecode(local.console_reports_env.JOBVM_ALERT_FACTS).channels == 3 && local.console_reports_env.JOBVM_WEEKLY_WEBHOOK_SECRET == "weekly-webhook"
    error_message = "want all policies, 3 channels and the name of the secret"
  }
  assert {
    condition     = !strcontains(jsonencode(local.console_reports_env), "example.com") && !strcontains(jsonencode(local.console_reports_env), "fake-token") && !strcontains(jsonencode(local.console_reports_env), "notificationChannels")
    error_message = "the facts must have no address, no token and no channel ID"
  }
}

run "some_policies" {
  command = plan

  variables {
    enable_console = true
    alerts         = { no_capacity_count = 0, zombie_ratio = 0, license = false, launch_brake = false, provision_failures = false }
  }

  assert {
    condition = local.alert_policies == sort([for name, n in {
      no_capacity        = length(google_monitoring_alert_policy.no_capacity)
      launch_errors      = length(google_monitoring_alert_policy.launch_errors)
      spend_check_errors = length(google_monitoring_alert_policy.spend_check_errors)
      no_webhook         = length(google_monitoring_alert_policy.no_webhook)
      queue_start        = length(google_monitoring_alert_policy.queue_start)
      queue_start_burn   = length(google_monitoring_alert_policy.queue_start_burn)
      infra_failures     = length(google_monitoring_alert_policy.infra_failures)
      zombies            = length(google_monitoring_alert_policy.zombies)
      task_delay         = length(google_monitoring_alert_policy.task_delay)
      quota              = length(google_monitoring_alert_policy.quota)
      advice_age         = length(google_monitoring_alert_policy.advice_age)
      image_age          = length(google_monitoring_alert_policy.image_age)
      license            = length(google_monitoring_alert_policy.license)
      license_events     = length(google_monitoring_alert_policy.license_events)
      canary             = length(google_monitoring_alert_policy.canary)
      provisioning       = length(google_monitoring_alert_policy.provisioning)
      github_budget      = length(google_monitoring_alert_policy.github_budget)
      seal_rotation      = length(google_monitoring_alert_policy.seal_rotation)
      egress_email       = length(google_monitoring_alert_policy.egress_email)
    } : name if n > 0])
    error_message = "local.alert_policies is not the list of the policies that exist"
  }
}

run "webhook_address_refused" {
  command = plan
  variables {
    enable_console               = true
    weekly_report_webhook_secret = "https://hooks.example.com/services/X"
  }
  expect_failures = [var.weekly_report_webhook_secret]
}

run "webhook_needs_the_console" {
  command = plan
  variables {
    weekly_report_webhook_secret = "weekly-webhook"
  }
  expect_failures = [var.weekly_report_webhook_secret]
}
