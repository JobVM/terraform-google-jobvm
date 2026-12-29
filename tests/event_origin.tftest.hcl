# The origin value of the events (events.tf, random_password.event_origin): the
# controller env, the two log sinks and the egress e-mail alert use the
# same value. An offline plan with mock providers.

mock_provider "google-beta" {}

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      name   = "projects/jobvm-fake-project/serviceAccounts/jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      email  = "jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      member = "serviceAccount:jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    }
  }
  mock_resource "google_logging_project_sink" {
    defaults = {
      writer_identity = "serviceAccount:sink@jobvm-fake-project.iam.gserviceaccount.com"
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

run "event_origin" {
  command = apply

  variables {
    events_bigquery    = true
    tasks_service      = true
    egress_alert_email = "ops@example.com"
  }

  assert {
    condition = alltrue([for s in google_cloud_run_v2_service.run : length([
      for e in s.template[0].containers[0].env : e.name
      if(e.name == "JOBVM_EVENT_ORIGIN_TOKEN" && e.value == random_password.event_origin.result) || (e.name == "JOBVM_EVENT_ORIGIN_SINCE" && e.value == time_offset.event_origin.rfc3339)
    ]) == 2])
    error_message = "Each Cloud Run service writes the origin value and knows its start time."
  }
  assert {
    condition = alltrue([for f in [
      google_logging_project_sink.insights[0].filter,
      google_logging_project_sink.events[0].filter,
      google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].filter,
    ] : strcontains(f, " AND jsonPayload.jobvm_origin=\"${random_password.event_origin.result}\"")])
    error_message = "The insights sink, the BigQuery sink and the egress e-mail take only lines with the origin value."
  }
  assert {
    condition     = strcontains(google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].filter, "jsonPayload.event=\"egress.alert\"") && strcontains(google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].filter, "jsonPayload.install=\"jobvm\"")
    error_message = "The policy matches the event egress.alert of this install."
  }
}

# A controller image older than 1.2.0 writes no origin value. A filter
# that asks for it stops the insights, the BigQuery sink and the e-mail.
run "older_controller_image" {
  command = apply

  variables {
    events_bigquery    = true
    egress_alert_email = "ops@example.com"
    controller_image   = "europe-docker.pkg.dev/octo-project/mirror/controller:v1.1.0"
  }

  assert {
    condition = alltrue([for f in [
      google_logging_project_sink.insights[0].filter,
      google_logging_project_sink.events[0].filter,
      google_monitoring_alert_policy.egress_email[0].conditions[0].condition_matched_log[0].filter,
    ] : !strcontains(f, "jobvm_origin") && strcontains(f, "jsonPayload.jobvm_event>=1")])
    error_message = "With a controller image older than 1.2.0, no filter asks for the origin value."
  }
  assert {
    condition     = alltrue([for s in google_cloud_run_v2_service.run : length([for e in s.template[0].containers[0].env : e if e.name == "JOBVM_EVENT_ORIGIN_TOKEN" && e.value != ""]) == 0])
    error_message = "With a controller image older than 1.2.0, the readers get no origin value."
  }
}

# The newer releases, a pre-release tag and a digest: the filters ask for
# the value.
run "newer_controller_image" {
  command = plan
  variables {
    controller_image = "ghcr.io/jobvm/controller:v1.2.0"
  }
  assert {
    condition     = local.event_origin_on
    error_message = "1.2.0 writes the origin value."
  }
}

run "prerelease_controller_image" {
  command = plan
  variables {
    controller_image = "ghcr.io/jobvm/controller:v0.9.0-test.1"
  }
  assert {
    condition     = local.event_origin_on
    error_message = "The version of a pre-release tag is not known."
  }
}

run "digest_controller_image" {
  command = plan
  variables {
    controller_image = "ghcr.io/jobvm/controller@sha256:1111111111111111111111111111111111111111111111111111111111111111"
  }
  assert {
    condition     = local.event_origin_on
    error_message = "The version of a digest is not known."
  }
}
