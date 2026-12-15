# The egress baseline (egress_baseline.tf):
# the topic, the publisher grant and the controller env. An offline plan
# with mock providers.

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

run "egress_default" {
  command = plan

  assert {
    condition     = length(google_pubsub_topic.egress_alerts) == 1 && google_pubsub_topic.egress_alerts[0].name == "jobvm-egress-alerts"
    error_message = "The alerts are on by default: Terraform makes the topic."
  }
  assert {
    condition     = length(google_pubsub_topic_iam_member.egress_alerts_publisher) == 1 && google_pubsub_topic_iam_member.egress_alerts_publisher[0].role == "roles/pubsub.publisher"
    error_message = "The controller can only publish to the topic."
  }
  assert {
    condition     = local.egress_baseline_env["JOBVM_EGRESS_BASELINE"] == "true" && local.egress_baseline_env["JOBVM_EGRESS_BASELINE_RUNS"] == "20" && local.egress_baseline_env["JOBVM_EGRESS_BASELINE_MIN_RUNS"] == "5"
    error_message = "The controller env has the defaults of the rule."
  }
}

run "egress_alerts_off" {
  command = plan

  variables {
    egress_baseline = { alerts = false, allow = ["corp.example.com", "*.mirror.example"] }
  }

  assert {
    condition     = length(google_pubsub_topic.egress_alerts) == 0 && local.egress_baseline_env["JOBVM_EGRESS_ALERT_TOPIC"] == ""
    error_message = "alerts = false: no topic and no topic env."
  }
  assert {
    condition     = local.egress_baseline_env["JOBVM_EGRESS_BASELINE_ALLOW"] == "corp.example.com,*.mirror.example"
    error_message = "The allow list goes to the controller."
  }
}

run "egress_off" {
  command = plan

  variables {
    egress_baseline = { enabled = false }
  }

  assert {
    condition     = length(google_pubsub_topic.egress_alerts) == 0 && local.egress_baseline_env["JOBVM_EGRESS_BASELINE"] == "false"
    error_message = "enabled = false turns the rule and the alerts off."
  }
}

run "egress_bad_min_runs" {
  command = plan

  variables {
    egress_baseline = { runs = 3, min_runs = 5 }
  }

  expect_failures = [var.egress_baseline]
}

run "egress_receivers_default_off" {
  command = plan

  assert {
    condition     = length(google_monitoring_alert_policy.egress_email) == 0 && length(google_monitoring_notification_channel.egress_email) == 0 && length(google_pubsub_subscription.egress_push) == 0 && length(google_service_account.egress_push) == 0
    error_message = "egress_alert_email and egress_alert_push_endpoint are off by default."
  }
  assert {
    condition     = local.egress_baseline_env["JOBVM_EGRESS_ALERT_POLICY"] == "" && output.egress_alert_push_service_account == null
    error_message = "No policy env and no push account by default."
  }
}

run "egress_email" {
  command = plan

  variables {
    egress_alert_email = "ci-security@example.com"
  }

  assert {
    condition     = length(google_monitoring_notification_channel.egress_email) == 1 && google_monitoring_notification_channel.egress_email[0].type == "email" && google_monitoring_notification_channel.egress_email[0].labels["email_address"] == "ci-security@example.com"
    error_message = "egress_alert_email makes one e-mail channel."
  }
  assert {
    condition     = length(google_monitoring_alert_policy.egress_email) == 1 && strcontains(google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].filter, "jsonPayload.event=\"egress.alert\"") && strcontains(google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].filter, "jsonPayload.install=\"jobvm\"")
    error_message = "The policy matches the event egress.alert of this install."
  }
  assert {
    condition     = google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].label_extractors["domains"] == "REGEXP_EXTRACT(jsonPayload.details.domain_list, \"^([^`[:cntrl:]]*)\")" && google_monitoring_alert_policy.egress_email[0].alert_strategy[0].notification_rate_limit[0].period == "300s"
    error_message = "The policy extracts the domains and has the rate limit of a log-based policy."
  }
  # Review 2026-11-29 morning, finding 6: the e-mail is markdown, and a
  # pull request controls the workflow name, the job name and the
  # domains. Each value is in a code span, and each extractor cuts the
  # value at the first backtick or control character.
  assert {
    condition = alltrue([
      for k in ["repo", "workflow", "job_name"] :
      google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].label_extractors[k] == "REGEXP_EXTRACT(jsonPayload.${k}, \"^([^`[:cntrl:]]*)\")"
    ])
    error_message = "Each label extractor cuts the value at the first backtick or control character."
  }
  assert {
    condition     = length(google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].label_extractors) == 4
    error_message = "The policy has no other label (a label with no cut could close a code span)."
  }
  assert {
    condition     = google_monitoring_alert_policy.egress_email[0].documentation[0].mime_type == "text/markdown" && alltrue([for k in ["repo", "workflow", "job_name", "domains"] : strcontains(google_monitoring_alert_policy.egress_email[0].documentation[0].content, "`$${log.extracted_label.${k}}`")])
    error_message = "The e-mail text puts each label value in a code span."
  }
  assert {
    condition     = length(regexall("\\$\\{log\\.extracted_label\\.[a-z_]+\\}", google_monitoring_alert_policy.egress_email[0].documentation[0].content)) == length(regexall("`\\$\\{log\\.extracted_label\\.[a-z_]+\\}`", google_monitoring_alert_policy.egress_email[0].documentation[0].content))
    error_message = "Each label value in the e-mail text is in a code span."
  }
  assert {
    condition     = length(google_monitoring_alert_policy.egress_email[0].notification_channels) == 1
    error_message = "The policy sends only to the egress channel, not to alert_emails."
  }
  assert {
    condition     = length(google_pubsub_subscription.egress_push) == 0
    error_message = "The e-mail makes no subscription."
  }
}

run "egress_push" {
  command = plan

  variables {
    egress_alert_push_endpoint = "https://hooks.example.com/jobvm?team=ci"
  }

  assert {
    condition     = length(google_pubsub_subscription.egress_push) == 1 && google_pubsub_subscription.egress_push[0].name == "jobvm-egress-push" && google_pubsub_subscription.egress_push[0].push_config[0].push_endpoint == "https://hooks.example.com/jobvm?team=ci"
    error_message = "egress_alert_push_endpoint makes the push subscription."
  }
  assert {
    condition     = google_pubsub_subscription.egress_push[0].push_config[0].oidc_token[0].audience == "https://hooks.example.com/jobvm?team=ci" && google_service_account.egress_push[0].account_id == "jobvm-egress"
    error_message = "The push has an OIDC token of jobvm-egress with the endpoint as the audience."
  }
  assert {
    condition     = google_service_account_iam_member.pubsub_signs_egress_push[0].role == "roles/iam.serviceAccountTokenCreator" && google_service_account_iam_member.pubsub_signs_egress_push[0].member == "serviceAccount:service-123456789012@gcp-sa-pubsub.iam.gserviceaccount.com"
    error_message = "Only the Pub/Sub service agent can make tokens of the push account."
  }
  assert {
    condition     = length(google_monitoring_alert_policy.egress_email) == 0 && local.egress_baseline_env["JOBVM_EGRESS_ALERT_POLICY"] == ""
    error_message = "The push makes no e-mail policy."
  }
}

run "egress_receivers_alerts_off" {
  command = plan

  variables {
    egress_baseline            = { alerts = false }
    egress_alert_email         = "ci-security@example.com"
    egress_alert_push_endpoint = "https://hooks.example.com/jobvm"
  }

  assert {
    condition     = length(google_monitoring_alert_policy.egress_email) == 0 && length(google_pubsub_subscription.egress_push) == 0 && length(google_service_account.egress_push) == 0
    error_message = "With the alerts off, the receivers make nothing."
  }
}

run "egress_bad_push_http" {
  command = plan

  variables {
    egress_alert_push_endpoint = "http://hooks.example.com/jobvm"
  }

  expect_failures = [var.egress_alert_push_endpoint]
}

run "egress_bad_push_space" {
  command = plan

  variables {
    egress_alert_push_endpoint = "https://hooks.example.com/a b"
  }

  expect_failures = [var.egress_alert_push_endpoint]
}

run "egress_bad_email" {
  command = plan

  variables {
    egress_alert_email = "a@b, c@d.example"
  }

  expect_failures = [var.egress_alert_email]
}
