# --- SLOs and alerts ----------------------------------------------------------
#
# The service level objectives (SLOs) of JobVM and their alert policies.
# All policies are behind var.alerts (monitoring.tf): a number field set
# to 0, or a bool field set to false, turns its policy off. The targets, the defaults and the reasons are in
# https://jobvm.dev/docs/observability, "SLOs and alerts".
#
# The PromQL policies accept a metric that does not exist yet: a missing
# metric gives no data, and the condition is false. The policy starts to
# work when the controller sends the metric.
#
# Two installs in one project write the same metric names. Each
# controller data point has the label jobvm_install (var.name, the env
# JOBVM_INSTALL of the controller). Each selector
# of a controller metric and the SLO filter select this install only.
# A series without the label (a controller before the label) does not
# match.

locals {
  # The PromQL label matcher of this install (see the top of this file).
  install_sel = "jobvm_install=\"${var.name}\""
  # The PromQL label matcher of the VMs of this install in a Compute
  # Engine metric (compute_googleapis_com:instance_uptime): the VM label
  # jobvm-install. A VM without the label belongs to the default install
  # (the controller gives the VMs of the default install no label), so the
  # default install also matches an empty value.
  vm_install_sel = var.name == "jobvm" ? "\"metadata_user_jobvm-install\"=~\"jobvm|\"" : "\"metadata_user_jobvm-install\"=\"${var.name}\""

  # A policy is on when var.alerts is set and its field is not 0 (a
  # number) or false (a bool). A null field gets its default value.
  slo_on = merge(
    { for k in [
      "queue_start_p95_seconds", "infra_success_target", "zombie_ratio", "task_delay_seconds",
      "quota_ratio", "advice_age_seconds", "canary_failure_minutes", "canary_start_seconds", "image_age_days",
      "github_budget_skips",
    ] : k => local.alerts_on && try(var.alerts[k], 0) > 0 },
    { for k in ["license", "launch_brake", "provision_failures", "seal_rotation"] : k => local.alerts_on && try(var.alerts[k], false) },
  )

  # Queue to start.
  queue_start_seconds = try(var.alerts.queue_start_p95_seconds, 120)
  queue_start_target  = coalesce(try(var.alerts.queue_start_target, null), 0.95)
  # Numbers in text: HCL numbers print with many digits, so format them.
  queue_start_pct = replace(format("%.2f", local.queue_start_target * 100), "/\\.?0+$/", "")

  # Infrastructure failures: the error budget is 1 - target.
  infra_budget  = 1 - coalesce(try(var.alerts.infra_success_target, null), 0.99)
  infra_classes = coalesce(try(var.alerts.infra_failure_classes, null), "runner_lost|preempted|vm_never_started|boot_failure|oom_kill|disk_full|network_github|max_hours")
  infra_pct     = replace(format("%.2f", local.infra_budget * 100), "/\\.?0+$/", "")
  infra_fast    = format("%.5f", 14.4 * local.infra_budget)
  infra_slow    = format("%.5f", 6 * local.infra_budget)
  infra_ratio = { for w in ["5m", "30m", "1h", "6h"] : w =>
    "(sum(rate(jobvm_job_failures_total{${local.install_sel}, class=~\"${local.infra_classes}\"}[${w}])) / sum(rate(jobvm_jobs_completed_total{${local.install_sel}}[${w}])))"
  }

  # The Cloud Tasks queues of this install.
  task_queue_ids = join("|", concat([google_cloud_tasks_queue.launch.name], google_cloud_tasks_queue.launch_shard[*].name, google_cloud_tasks_queue.completion[*].name, google_cloud_tasks_queue.serverless[*].name))

  # The Compute Engine quotas of the regions that JobVM uses. The usage
  # and the limit metrics have sparse points: the usage window is 1 hour
  # and the limit window is 1 day (measured on 2026-11-23 in a test project).
  quota_regions = join("|", distinct(concat([var.region], var.overflow_regions)))
  quota_metrics = "compute.googleapis.com/((.*_)?cpus|instances|(regional_)?in_use_addresses|disks_total_storage|ssd_total_storage|hyperdisk_balanced_total_storage)"
  quota_usage   = "max by (quota_metric, location) (max_over_time(serviceruntime_googleapis_com:quota_allocation_usage{monitored_resource=\"consumer_quota\", service=\"compute.googleapis.com\", quota_metric=~\"${local.quota_metrics}\", quota_metric!~\".*committed.*\", location=~\"${local.quota_regions}\"}[1h]))"
  quota_limit   = "(max by (quota_metric, location) (max_over_time(serviceruntime_googleapis_com:quota_limit{monitored_resource=\"consumer_quota\", service=\"compute.googleapis.com\", location=~\"${local.quota_regions}\"}[1d])) > 0)"
}

# --- Queue to start -----------------------------------------------------------

# The SLI object in Cloud Monitoring: the share of jobs that start within
# queue_start_p95_seconds (a request-based distribution cut of the queue
# time histogram). Cloud Monitoring shows the error budget on the
# "Services" page.
resource "google_monitoring_custom_service" "jobvm" {
  count        = local.slo_on.queue_start_p95_seconds ? 1 : 0
  project      = var.project_id
  service_id   = "${var.name}-jobs"
  display_name = "JobVM (${var.name}): job start"
  depends_on   = [google_project_service.telemetry]
}

resource "google_monitoring_slo" "queue_start" {
  count               = local.slo_on.queue_start_p95_seconds ? 1 : 0
  project             = var.project_id
  service             = google_monitoring_custom_service.jobvm[0].service_id
  slo_id              = "queue-start"
  display_name        = "${local.queue_start_pct}% of jobs start within ${local.queue_start_seconds} s (28 days)"
  goal                = local.queue_start_target
  rolling_period_days = 28
  request_based_sli {
    distribution_cut {
      distribution_filter = "metric.type=\"prometheus.googleapis.com/jobvm_job_queue_duration_seconds/histogram\" resource.type=\"prometheus_target\" metric.label.jobvm_install=\"${var.name}\""
      range {
        min = 0
        max = local.queue_start_seconds
      }
    }
  }
}

# A threshold rule: the queue time percentile over 30 minutes is above the
# limit for 15 minutes, with at least 10 jobs (one slow job alone does not
# page).
resource "google_monitoring_alert_policy" "queue_start" {
  count                 = local.slo_on.queue_start_p95_seconds ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: slow job start (queue to start p${local.queue_start_pct})"
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content   = "The p${local.queue_start_pct} time from job queued to job started is above ${local.queue_start_seconds} s for 15 minutes. See the dashboard \"${local.dashboard_prefix}SLOs\" and \"${local.dashboard_prefix}job start latency\". Usual causes: no capacity (fallbacks), a full quota, slow Cloud Tasks, or GitHub delays."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "queue to start p${local.queue_start_pct} > ${local.queue_start_seconds} s"
    condition_prometheus_query_language {
      query               = "histogram_quantile(${local.queue_start_target}, sum by (le) (rate(jobvm_job_queue_duration_seconds_bucket{${local.install_sel}}[30m]))) > ${local.queue_start_seconds} and on() sum(increase(jobvm_job_queue_duration_seconds_count{${local.install_sel}}[30m])) >= 10"
      duration            = "900s"
      evaluation_interval = "60s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# Burn-rate rules on the SLO (multi-window, from the Google SRE workbook):
# fast burn (1 h at 14.4 times the budget rate: 2% of the 28-day budget)
# and slow burn (6 h at 6 times: 5% of the budget).
resource "google_monitoring_alert_policy" "queue_start_burn" {
  count                 = local.slo_on.queue_start_p95_seconds ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: job start SLO error budget burn"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "Too many jobs wait more than ${local.queue_start_seconds} s for their start. The SLO \"${google_monitoring_slo.queue_start[0].display_name}\" uses its error budget too fast. See the Cloud Monitoring page \"Services\" and the dashboard \"${local.dashboard_prefix}SLOs\"."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "fast burn: 1 h burn rate > 14.4"
    condition_threshold {
      filter          = "select_slo_burn_rate(\"${google_monitoring_slo.queue_start[0].name}\", \"3600s\")"
      comparison      = "COMPARISON_GT"
      threshold_value = 14.4
      duration        = "0s"
    }
  }
  conditions {
    display_name = "slow burn: 6 h burn rate > 6"
    condition_threshold {
      filter          = "select_slo_burn_rate(\"${google_monitoring_slo.queue_start[0].name}\", \"21600s\")"
      comparison      = "COMPARISON_GT"
      threshold_value = 6
      duration        = "0s"
    }
  }
}

# --- Infrastructure failures --------------------------------------------------

# jobvm_job_failures_total{class} counts the jobs that failed, by failure
# class. The classes in infra_failure_classes (a regular expression) are
# the failures of JobVM or the cloud, not of the job code. Multi-window
# burn rates on all completed jobs.
resource "google_monitoring_alert_policy" "infra_failures" {
  count                 = local.slo_on.infra_success_target ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: infrastructure failure rate (SLO burn)"
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content   = "More jobs fail because of the infrastructure (classes ${local.infra_classes}) than the SLO allows (${local.infra_pct}% of the jobs). Read `jobvm events` and the dashboard \"${local.dashboard_prefix}failures and preemptions\"."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "fast burn: 1 h and 5 min > 14.4 x budget"
    condition_prometheus_query_language {
      query               = "${local.infra_ratio["1h"]} > ${local.infra_fast} and on() ${local.infra_ratio["5m"]} > ${local.infra_fast}"
      duration            = "0s"
      evaluation_interval = "60s"
    }
  }
  conditions {
    display_name = "slow burn: 6 h and 30 min > 6 x budget"
    condition_prometheus_query_language {
      query               = "${local.infra_ratio["6h"]} > ${local.infra_slow} and on() ${local.infra_ratio["30m"]} > ${local.infra_slow}"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Zombie VMs ---------------------------------------------------------------

resource "google_monitoring_alert_policy" "zombies" {
  count                 = local.slo_on.zombie_ratio ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: zombie VM rate"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "More than ${replace(format("%.2f", var.alerts.zombie_ratio * 100), "/\\.?0+$/", "")}% of the deleted VMs in 1 hour were zombies (vm.deleted with no_runner or runner_idle): the VM started, but no job ran on it. You pay for these VMs. Read `jobvm events --event vm.deleted` and the runner.swap events."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "zombie VMs / deleted VMs over 1 h"
    condition_prometheus_query_language {
      query               = "(sum(increase(jobvm_events_total{${local.install_sel}, event=\"vm.deleted\", reason=~\"no_runner|runner_idle\"}[1h])) / sum(increase(jobvm_events_total{${local.install_sel}, event=\"vm.deleted\"}[1h]))) > ${var.alerts.zombie_ratio} and on() sum(increase(jobvm_events_total{${local.install_sel}, event=\"vm.deleted\", reason=~\"no_runner|runner_idle\"}[1h])) >= 3"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Cloud Tasks backlog ------------------------------------------------------

# Cloud Tasks has no metric for the age of the oldest task (we listed the
# metric descriptors on 2026-11-23). The attempt delay (the actual attempt
# time minus the scheduled time) grows when the queue has a backlog, so
# its p95 is the backlog signal.
resource "google_monitoring_alert_policy" "task_delay" {
  count                 = local.slo_on.task_delay_seconds ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: Cloud Tasks backlog (launch tasks run late)"
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content   = "The p95 delay of the Cloud Tasks attempts of a JobVM queue is more than ${var.alerts.task_delay_seconds} s for 10 minutes. Launch tasks wait in the queue, so jobs start late. Check the queue rate limits, the Cloud Run instance limit and the controller errors."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "p95 attempt delay > ${var.alerts.task_delay_seconds} s"
    condition_prometheus_query_language {
      query               = "histogram_quantile(0.95, sum by (le, queue_id) (rate(cloudtasks_googleapis_com:queue_task_attempt_delays_bucket{monitored_resource=\"cloud_tasks_queue\", queue_id=~\"${local.task_queue_ids}\"}[10m]))) / 1000 > ${var.alerts.task_delay_seconds}"
      duration            = "600s"
      evaluation_interval = "60s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Quota headroom -----------------------------------------------------------

resource "google_monitoring_alert_policy" "quota" {
  count                 = local.slo_on.quota_ratio ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: Compute Engine quota almost full"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "A Compute Engine quota (vCPUs, a family vCPU quota, instances, in-use IP addresses or disk size) in a JobVM region is more than ${replace(format("%.2f", var.alerts.quota_ratio * 100), "/\\.?0+$/", "")}% used. New VMs then fail with a quota error. Run `jobvm quota` and send a quota request (https://jobvm.dev/docs/quotas)."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "quota usage / limit >= ${var.alerts.quota_ratio}"
    condition_prometheus_query_language {
      query               = "${local.quota_usage} / on (quota_metric, location) ${local.quota_limit} >= ${var.alerts.quota_ratio}"
      duration            = "600s"
      evaluation_interval = "300s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Capacity advice cache age ------------------------------------------------

resource "google_monitoring_alert_policy" "advice_age" {
  count                 = local.slo_on.advice_age_seconds && var.capacity_advice ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: capacity advice cache is old"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "The newest capacity advice of a region is older than ${var.alerts.advice_age_seconds} s. The launcher ignores old advice (fail-open), so the zone order is not tuned. Run `jobvm doctor --stage deployed` (check gcp.capacity-advice) and read the capacity advice requests (https://jobvm.dev/docs/capacity-advice)."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "jobvm_capacity_advice_age_seconds > ${var.alerts.advice_age_seconds}"
    condition_prometheus_query_language {
      query               = "min by (region) (jobvm_capacity_advice_age_seconds{${local.install_sel}}) > ${var.alerts.advice_age_seconds}"
      duration            = "600s"
      evaluation_interval = "300s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Runner image age -----------------------------------------------------------

# jobvm_image_age_days{family} is the age of the newest image of each
# image family of the install plan (the controller reads the image
# creation time every 6 hours). An old image misses security updates and
# new tool versions.
resource "google_monitoring_alert_policy" "image_age" {
  count                 = local.slo_on.image_age_days ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: runner image is old"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "The newest image of a runner image family is older than ${var.alerts.image_age_days} days. Build the image again with the JobVM image build, then run `jobvm doctor --stage deployed` (check gcp.images). To compare the image with the GitHub-hosted runner image, run the image drift check of the JobVM image build."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "jobvm_image_age_days > ${var.alerts.image_age_days}"
    condition_prometheus_query_language {
      query               = "max by (family) (jobvm_image_age_days{${local.install_sel}}) > ${var.alerts.image_age_days}"
      duration            = "3600s"
      evaluation_interval = "600s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- License state ------------------------------------------------------------

# jobvm_license_state{state} is 1 for the current state (valid, expired,
# none) and 0 for the others. Each controller instance reports it, so the
# alert stays on while the state is not valid. A clone suspicion and a
# failed refresh do not change the state: they come only as the event
# license.state.
resource "google_monitoring_alert_policy" "license" {
  count                 = local.slo_on.license ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: license not valid"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "The license state is expired or none, or the license server suspects a copied install. JobVM never refuses a job, but without a valid lease it runs in degraded mode (at most 2 runners). Run `jobvm license status` (https://jobvm.dev/docs/license)."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "license state expired or none"
    condition_prometheus_query_language {
      query               = "max by (state) (jobvm_license_state{${local.install_sel}, state=~\"expired|none\"}) == 1"
      duration            = "600s"
      evaluation_interval = "300s"
    }
  }
  conditions {
    display_name = "license server suspects a copied install"
    condition_prometheus_query_language {
      query               = "sum(increase(jobvm_events_total{${local.install_sel}, event=\"license.state\", reason=\"clone_suspected\"}[1h])) > 0"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }
  conditions {
    display_name = "3 or more failed lease refreshes in 1 day"
    condition_prometheus_query_language {
      query               = "sum(increase(jobvm_events_total{${local.install_sel}, event=\"license.state\", reason=\"refresh_error\"}[1d])) >= 3"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Canary -------------------------------------------------------------------

# jobvm_canary_success{label} is 1 after a successful canary run and 0
# after a failed one. jobvm_canary_start_seconds{label} is a histogram of
# the time from the dispatch to the job start (canary.tf).
resource "google_monitoring_alert_policy" "canary" {
  count                 = local.canary_on && (local.slo_on.canary_failure_minutes || local.slo_on.canary_start_seconds) ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: canary job failed or slow"
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content   = "A canary job of JobVM failed, did not start, or started slowly. The canary runs in ${var.canary.repo} (${var.canary.workflow}) on ${var.canary.schedule}. Open the workflow runs of the canary and the dashboard \"${local.dashboard_prefix}SLOs\"."
    mime_type = "text/markdown"
  }
  dynamic "conditions" {
    for_each = local.slo_on.canary_failure_minutes ? [var.alerts.canary_failure_minutes] : []
    content {
      display_name = "no successful canary in ${conditions.value} min"
      condition_prometheus_query_language {
        query               = "max by (label) (max_over_time(jobvm_canary_success{${local.install_sel}}[${conditions.value}m])) == 0"
        duration            = "0s"
        evaluation_interval = "300s"
      }
    }
  }
  dynamic "conditions" {
    for_each = local.slo_on.canary_failure_minutes ? [var.alerts.canary_failure_minutes] : []
    content {
      display_name = "no canary started in ${conditions.value * 2} min"
      condition_prometheus_query_language {
        query               = "absent_over_time(jobvm_canary_start_seconds_count{${local.install_sel}}[${conditions.value * 2}m])"
        duration            = "0s"
        evaluation_interval = "300s"
      }
    }
  }
  dynamic "conditions" {
    for_each = local.slo_on.canary_start_seconds ? [var.alerts.canary_start_seconds] : []
    content {
      display_name = "canary start p95 over 1 h > ${conditions.value} s"
      condition_prometheus_query_language {
        query               = "histogram_quantile(0.95, sum by (le, label) (rate(jobvm_canary_start_seconds_bucket{${local.install_sel}}[1h]))) > ${conditions.value}"
        duration            = "0s"
        evaluation_interval = "300s"
      }
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Launch brake and provisioning failures ----------------------------------

# jobvm_launch_brake_active is 1 while the launch brake is on: new VMs got
# no jobs from GitHub, so the controller starts few new VMs
# (the launch brake of the controller). job.provision_failed is a job that
# got no runner after all retries of the controller.
resource "google_monitoring_alert_policy" "provisioning" {
  count                 = local.slo_on.launch_brake || local.slo_on.provision_failures ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: launch brake on or jobs with no runner"
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content   = "The launch brake is on (new runner VMs got no jobs from GitHub; check https://www.githubstatus.com), or a job got no runner after all retries (quota, capacity or permission). Run `jobvm doctor --stage deployed` (check gcp.provisioning) and `jobvm events --event launch.brake` or `--event job.provision_failed`."
    mime_type = "text/markdown"
  }
  dynamic "conditions" {
    for_each = local.slo_on.launch_brake ? [1] : []
    content {
      display_name = "launch brake on"
      condition_prometheus_query_language {
        query               = "max(jobvm_launch_brake_active{${local.install_sel}}) == 1"
        duration            = "0s"
        evaluation_interval = "60s"
      }
    }
  }
  dynamic "conditions" {
    for_each = local.slo_on.provision_failures ? [1] : []
    content {
      display_name = "jobs with no runner after all retries in 1 h"
      condition_prometheus_query_language {
        query               = "sum(increase(jobvm_events_total{${local.install_sel}, event=\"job.provision_failed\"}[1h])) > 0"
        duration            = "0s"
        evaluation_interval = "300s"
      }
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- GitHub budget guard ------------------------------------------------------

# The controller writes the event github.budget (reason optional_skipped)
# each time that the GitHub budget guard skips an optional GitHub step:
# the core rate limit of an owner is low (https://jobvm.dev/docs/events).
# A few skips in a burst are normal. Many skips in 1 hour tell that the
# budget stays low, and that the swap, the spare check and the free list
# do less work.
resource "google_monitoring_alert_policy" "github_budget" {
  count                 = local.slo_on.github_budget_skips ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: GitHub budget guard skips optional steps"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "The GitHub budget guard skipped ${var.alerts.github_budget_skips} or more optional GitHub steps in 1 hour: the core rate limit of an owner is low. Jobs still run, but the swap, the spare check and the free list do less work. Run `jobvm doctor --stage deployed` (check gcp.github-budget) and `jobvm events --event github.budget`. See the dashboard \"${local.dashboard_prefix}failures and preemptions\"."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "github.budget events in 1 h >= ${var.alerts.github_budget_skips}"
    condition_prometheus_query_language {
      query               = "sum(increase(jobvm_events_total{${local.install_sel}, event=\"github.budget\"}[1h])) >= ${var.alerts.github_budget_skips}"
      duration            = "0s"
      evaluation_interval = "300s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Seal key rotation --------------------------------------------------------

# The seal key rotation (serverless_seal_rotation, serverless.tf) writes
# no metric. The controller writes a warning log line when a rotation
# fails ("janitor: seal key rotation" with err), and when the secret
# reads fail and the key ring is older than one rotation period
# ("seal key: the secret read fails, ..."). A log match finds them (the
# message and the field err, not the severity). The
# lines have no key. The rate limit sends at most one notification each
# hour (the janitor tries again each 10 min).
locals {
  seal_rotation_alert_filter = join(" AND ", [
    "resource.type=\"cloud_run_revision\"",
    "resource.labels.service_name=(${join(" OR ", [for s in values(local.run_services) : "\"${s.name}\""])})",
    # The Info line of a good rotation has the same message, but no err.
    "((jsonPayload.message=\"janitor: seal key rotation\" AND jsonPayload.err:*) OR jsonPayload.message:\"seal key: the secret read fails\")",
  ])
}

resource "google_monitoring_alert_policy" "seal_rotation" {
  count                 = local.slo_on.seal_rotation && local.serverless && var.serverless_seal_rotation ? 1 : 0
  project               = var.project_id
  display_name          = "JobVM: seal key rotation failed"
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content   = "The seal key rotation of the serverless runners failed, or the controller cannot read the seal key secret and its key ring is older than one rotation period. The current ring stays good for one more period. After that, a serverless job can fail to open its JIT config. Read the controller logs (message \"janitor: seal key rotation\" or \"seal key: the secret read fails\") and check the rights of the controller on the secret ${var.name}-serverless-seal-key. See https://jobvm.dev/docs/observability, \"SLOs and alerts\"."
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "seal key rotation warning log line"
    condition_matched_log {
      filter = local.seal_rotation_alert_filter
    }
  }
  alert_strategy {
    notification_rate_limit {
      period = "3600s"
    }
    auto_close = "1800s"
  }
  depends_on = [google_project_service.telemetry]
}
