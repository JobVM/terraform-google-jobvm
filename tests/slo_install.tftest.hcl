# The SLO and alert queries select the metrics of this install only
# Each controller data point has the label jobvm_install
# (var.name). Each selector of a controller metric in a PromQL query, and
# the filter of the queue start SLO, must have this label. An offline
# plan with mock providers: `tofu test` or `terraform test` in
# terraform/.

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
  name                    = "jobvm-byo"
  alerts                  = {}
  canary                  = { enabled = true, repo = "octo-org/canary" }
}

run "slo_install_label" {
  command = plan

  assert {
    condition     = length(google_monitoring_alert_policy.canary) == 1 && length(google_monitoring_alert_policy.provisioning) == 1 && length(google_monitoring_alert_policy.advice_age) == 1 && length(google_monitoring_alert_policy.github_budget) == 1
    error_message = "the test needs all the policies with a controller metric"
  }
  assert {
    condition = alltrue([for q in flatten([for p in concat(
      google_monitoring_alert_policy.no_capacity, google_monitoring_alert_policy.launch_errors,
      google_monitoring_alert_policy.spend_check_errors, google_monitoring_alert_policy.no_webhook,
      google_monitoring_alert_policy.queue_start, google_monitoring_alert_policy.infra_failures,
      google_monitoring_alert_policy.zombies, google_monitoring_alert_policy.advice_age,
      google_monitoring_alert_policy.image_age, google_monitoring_alert_policy.license,
      google_monitoring_alert_policy.license_events, google_monitoring_alert_policy.canary, google_monitoring_alert_policy.provisioning,
      google_monitoring_alert_policy.github_budget,
      ) : [for c in p.conditions : [for x in c.condition_prometheus_query_language : x.query]]]) :
      length(regexall("jobvm_[a-z_]+[\\[)]", q)) == 0 &&
      length(regexall("jobvm_[a-z_]+\\{", q)) == length(regexall("jobvm_[a-z_]+\\{jobvm_install=\"jobvm-byo\"[,}]", q))
    ])
    error_message = "each selector of a controller metric in a PromQL query must have jobvm_install=\"jobvm-byo\""
  }
  # A new project has no jobvm_* metric before the first data point.
  # Without disable_metric_validation, Cloud Monitoring refuses the
  # policy ("The following PromQL metric(s) are invalid").
  assert {
    condition = alltrue(flatten([for p in concat(
      google_monitoring_alert_policy.no_capacity, google_monitoring_alert_policy.launch_errors,
      google_monitoring_alert_policy.spend_check_errors, google_monitoring_alert_policy.no_webhook,
      google_monitoring_alert_policy.queue_start, google_monitoring_alert_policy.infra_failures,
      google_monitoring_alert_policy.zombies, google_monitoring_alert_policy.task_delay,
      google_monitoring_alert_policy.quota, google_monitoring_alert_policy.advice_age,
      google_monitoring_alert_policy.image_age, google_monitoring_alert_policy.license,
      google_monitoring_alert_policy.license_events, google_monitoring_alert_policy.canary, google_monitoring_alert_policy.provisioning,
      google_monitoring_alert_policy.github_budget,
    ) : [for c in p.conditions : [for x in c.condition_prometheus_query_language : x.disable_metric_validation == true]]]))
    error_message = "each PromQL condition must have disable_metric_validation = true (a new project has no jobvm_* metric yet)"
  }
  assert {
    condition     = google_monitoring_slo.queue_start[0].request_based_sli[0].distribution_cut[0].distribution_filter == "metric.type=\"prometheus.googleapis.com/jobvm_job_queue_duration_seconds/histogram\" resource.type=\"prometheus_target\" metric.label.jobvm_install=\"jobvm-byo\""
    error_message = "the SLO filter must select the install jobvm-byo"
  }
  assert {
    condition     = google_monitoring_alert_policy.infra_failures[0].conditions[0].condition_prometheus_query_language[0].query == "((sum(rate(jobvm_job_failures_total{jobvm_install=\"jobvm-byo\", class=~\"runner_lost|runner_crashed|preempted|vm_never_started|boot_failure|oom_kill|disk_full|network_github|max_hours\"}[1h])) / sum(rate(jobvm_jobs_completed_total{jobvm_install=\"jobvm-byo\"}[1h]))) > 0.14400 and on() (sum(rate(jobvm_job_failures_total{jobvm_install=\"jobvm-byo\", class=~\"runner_lost|runner_crashed|preempted|vm_never_started|boot_failure|oom_kill|disk_full|network_github|max_hours\"}[5m])) / sum(rate(jobvm_jobs_completed_total{jobvm_install=\"jobvm-byo\"}[5m]))) > 0.14400) or ((sum(rate(jobvm_job_failures_total{jobvm_install=\"jobvm-byo\", class=~\"runner_lost|runner_crashed|preempted|vm_never_started|boot_failure|oom_kill|disk_full|network_github|max_hours\"}[6h])) / sum(rate(jobvm_jobs_completed_total{jobvm_install=\"jobvm-byo\"}[6h]))) > 0.06000 and on() (sum(rate(jobvm_job_failures_total{jobvm_install=\"jobvm-byo\", class=~\"runner_lost|runner_crashed|preempted|vm_never_started|boot_failure|oom_kill|disk_full|network_github|max_hours\"}[30m])) / sum(rate(jobvm_jobs_completed_total{jobvm_install=\"jobvm-byo\"}[30m]))) > 0.06000)"
    error_message = "the burn rate query of the infrastructure failures must join the fast burn and the slow burn with or, for the install jobvm-byo"
  }
  assert {
    condition     = google_monitoring_alert_policy.provisioning[0].conditions[0].condition_prometheus_query_language[0].query == "(sum(increase(jobvm_events_total{jobvm_install=\"jobvm-byo\", event=\"job.provision_failed\"}[1h])) > 0) or (max(jobvm_launch_brake_active{jobvm_install=\"jobvm-byo\"}) == 1)"
    error_message = "the provisioning query must join its two rules with or, for the install jobvm-byo"
  }
  assert {
    condition     = google_monitoring_alert_policy.queue_start[0].conditions[0].condition_prometheus_query_language[0].query == "histogram_quantile(0.95, sum by (le) (rate(jobvm_job_queue_duration_seconds_bucket{jobvm_install=\"jobvm-byo\"}[30m]))) > 120 and on() sum(increase(jobvm_job_queue_duration_seconds_count{jobvm_install=\"jobvm-byo\"}[30m])) >= 10"
    error_message = "the queue start query must select the install jobvm-byo"
  }
}

# The GitHub budget guard alert: 20 or more github.budget events in 1 h
# (the default of alerts.github_budget_skips).
run "github_budget_alert" {
  command = plan

  assert {
    condition     = google_monitoring_alert_policy.github_budget[0].conditions[0].condition_prometheus_query_language[0].query == "sum(increase(jobvm_events_total{jobvm_install=\"jobvm-byo\", event=\"github.budget\"}[1h])) >= 20"
    error_message = "the github.budget alert must count the events of the install jobvm-byo in 1 h, at 20 or more"
  }
  assert {
    condition     = google_monitoring_alert_policy.github_budget[0].severity == "WARNING"
    error_message = "the github.budget alert is a warning"
  }
}

run "github_budget_alert_threshold" {
  command = plan
  variables {
    alerts = { github_budget_skips = 50 }
  }

  assert {
    condition     = endswith(google_monitoring_alert_policy.github_budget[0].conditions[0].condition_prometheus_query_language[0].query, "[1h])) >= 50")
    error_message = "github_budget_skips must set the threshold of the github.budget alert"
  }
}

# The seal key rotation alert: only with serverless_seal_rotation (opt-in).
run "seal_rotation_alert_off_by_default" {
  command = plan
  variables {
    serverless_runners = true
    serverless_images  = { base = "us-central1-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.seal_rotation) == 0
    error_message = "without serverless_seal_rotation there is no seal rotation alert"
  }
}

run "seal_rotation_alert_on" {
  command = plan
  variables {
    serverless_runners       = true
    serverless_images        = { base = "us-central1-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
    serverless_seal_rotation = true
  }

  assert {
    condition     = length(google_monitoring_alert_policy.seal_rotation) == 1
    error_message = "serverless_seal_rotation = true with alerts must make the seal rotation alert"
  }
  assert {
    condition     = google_monitoring_alert_policy.seal_rotation[0].conditions[0].condition_matched_log[0].filter == "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=(\"jobvm-byo-controller\") AND ((jsonPayload.message=\"janitor: seal key rotation\" AND jsonPayload.err:*) OR jsonPayload.message:\"seal key: the secret read fails\")"
    error_message = "the seal rotation alert must match the warning lines of the controller of the install jobvm-byo"
  }
}

run "seal_rotation_alert_false" {
  command = plan
  variables {
    serverless_runners       = true
    serverless_images        = { base = "us-central1-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
    serverless_seal_rotation = true
    alerts                   = { seal_rotation = false }
  }

  assert {
    condition     = length(google_monitoring_alert_policy.seal_rotation) == 0
    error_message = "seal_rotation = false must turn off the seal rotation alert"
  }
}
