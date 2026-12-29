# --- SLOs and alerts ----------------------------------------------------------
#
# The service level objectives (SLOs) of JobVM and their alert policies.
# All policies are behind var.alerts (monitoring.tf): a number field set
# to 0, or a bool field set to false, turns its policy off. The targets, the defaults and the reasons are in
# https://jobvm.dev/docs/observability, "SLOs and alerts".
#
# By default, Cloud Monitoring accepts a PromQL policy only when each
# metric of its query exists. Each PromQL condition of the module sets
# disable_metric_validation = true, so the first apply in a new project
# does not depend on data points (see time_sleep.alert_metrics below).
# A metric without new data gives no data, and the condition is false
# (except absent_over_time).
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
  infra_classes = coalesce(try(var.alerts.infra_failure_classes, null), "runner_lost|runner_crashed|preempted|vm_never_started|boot_failure|oom_kill|disk_full|network_github|max_hours")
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

# --- Metrics of the alert policies -------------------------------------------

# Cloud Monitoring refuses a PromQL alert policy when a metric of its
# query does not exist in the project ("The following PromQL metric(s)
# are invalid", measured on 2026-12-14). A metric exists after its first
# data point. The seed points and this wait were not sufficient in a new
# project (2026-12-19: 8 policies failed). Thus each PromQL condition
# sets disable_metric_validation = true (provider 6.13.0 and later). Then
# Cloud Monitoring does not check that the metrics exist.
#
# The seeds and this wait stay as a second layer. Each controller
# instance sends one zero point for each controller metric of these
# policies in its warm-up, before Cloud Run marks the revision ready
# (https://jobvm.dev/docs/observability, "SLOs and alerts"). This wait
# gives Cloud Monitoring time to make the metrics before the policies.
# It runs again when the controller image changes.
resource "time_sleep" "alert_metrics" {
  count           = local.alerts_on ? 1 : 0
  create_duration = "60s"
  triggers = {
    image = local.controller_image
  }
  depends_on = [google_cloud_run_v2_service.run]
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
  display_name          = local.alert_titles.queue_start
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The p${local.queue_start_pct} time from job queued to job started is above ${local.queue_start_seconds} s for 15 minutes.",
      "**Do jobs stop?** No. Jobs start late.",
      local.alert_first.queue_start,
      "**Then:** find the slow phase. Usual causes: no capacity (fallbacks), a full quota, slow Cloud Tasks, or GitHub delays. See the dashboards \"${local.dashboard_prefix}SLOs\" and \"${local.dashboard_prefix}job start latency\". This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "queue to start p${local.queue_start_pct} > ${local.queue_start_seconds} s"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "histogram_quantile(${local.queue_start_target}, sum by (le) (rate(jobvm_job_queue_duration_seconds_bucket{${local.install_sel}}[30m]))) > ${local.queue_start_seconds} and on() sum(increase(jobvm_job_queue_duration_seconds_count{${local.install_sel}}[30m])) >= 10"
      duration                  = "900s"
      evaluation_interval       = "60s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# Burn-rate rules on the SLO (multi-window, from the Google SRE workbook):
# fast burn (1 h at 14.4 times the budget rate: 2% of the 28-day budget)
# and slow burn (6 h at 6 times: 5% of the budget).
resource "google_monitoring_alert_policy" "queue_start_burn" {
  count                 = local.slo_on.queue_start_p95_seconds ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.queue_start_burn
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "Too many jobs wait more than ${local.queue_start_seconds} s for their start. The SLO \"${google_monitoring_slo.queue_start[0].display_name}\" uses its error budget too fast.",
      "**Do jobs stop?** No. Jobs start late.",
      local.alert_first.queue_start_burn,
      "**Then:** find the slow phase. See the Cloud Monitoring page \"Services\" and the dashboard \"${local.dashboard_prefix}SLOs\". This alert closes by itself when the cause is gone.",
    ])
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
  display_name          = local.alert_titles.infra_failures
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "More jobs fail because of the infrastructure than the SLO allows (${local.infra_pct}% of the jobs).",
      "**Do jobs stop?** Yes. These jobs failed.",
      local.alert_first.infra_failures,
      "**Then:** find the class that most jobs have (${replace(local.infra_classes, "|", ", ")}), correct its cause, and run the jobs again. See the dashboard \"${local.dashboard_prefix}failures and preemptions\". This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  # One PromQL condition: Cloud Monitoring refuses a policy with more
  # than one (measured on 2026-12-14). "or" joins the fast burn and the
  # slow burn; the policy fires when one of them is true.
  conditions {
    display_name = "fast burn (1 h and 5 min > 14.4 x budget) or slow burn (6 h and 30 min > 6 x budget)"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "(${local.infra_ratio["1h"]} > ${local.infra_fast} and on() ${local.infra_ratio["5m"]} > ${local.infra_fast}) or (${local.infra_ratio["6h"]} > ${local.infra_slow} and on() ${local.infra_ratio["30m"]} > ${local.infra_slow})"
      duration                  = "0s"
      evaluation_interval       = "60s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# --- Zombie VMs ---------------------------------------------------------------

resource "google_monitoring_alert_policy" "zombies" {
  count                 = local.slo_on.zombie_ratio ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.zombies
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "More than ${replace(format("%.2f", var.alerts.zombie_ratio * 100), "/\\.?0+$/", "")}% of the deleted VMs in 1 hour were zombies: the VM started, but no job ran on it.",
      "**Do jobs stop?** No. But you pay for these VMs.",
      local.alert_first.zombies,
      "**Then:** look at the VMs with the reason `no_runner` or `runner_idle`, and at the `runner.swap` events. This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "zombie VMs / deleted VMs over 1 h"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "(sum(increase(jobvm_events_total{${local.install_sel}, event=\"vm.deleted\", reason=~\"no_runner|runner_idle\"}[1h])) / sum(increase(jobvm_events_total{${local.install_sel}, event=\"vm.deleted\"}[1h]))) > ${var.alerts.zombie_ratio} and on() sum(increase(jobvm_events_total{${local.install_sel}, event=\"vm.deleted\", reason=~\"no_runner|runner_idle\"}[1h])) >= 3"
      duration                  = "0s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# --- Cloud Tasks backlog ------------------------------------------------------

# Cloud Tasks has no metric for the age of the oldest task (we listed the
# metric descriptors on 2026-11-23). The attempt delay (the actual attempt
# time minus the scheduled time) grows when the queue has a backlog, so
# its p95 is the backlog signal.
resource "google_monitoring_alert_policy" "task_delay" {
  count                 = local.slo_on.task_delay_seconds ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.task_delay
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The p95 delay of the Cloud Tasks attempts of a JobVM queue is more than ${var.alerts.task_delay_seconds} s for 10 minutes.",
      "**Do jobs stop?** No. Launch tasks wait in the queue, so jobs start late.",
      local.alert_first.task_delay,
      "**Then:** look for the queue with many tasks. The check can be green, because it warns only after 3 tries or 30 minutes. The alert also counts the completion queues (check gcp.tasks-completion). Check the queue rate limits, the Cloud Run instance limit and the controller errors. This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "p95 attempt delay > ${var.alerts.task_delay_seconds} s"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "histogram_quantile(0.95, sum by (le, queue_id) (rate(cloudtasks_googleapis_com:queue_task_attempt_delays_bucket{monitored_resource=\"cloud_tasks_queue\", queue_id=~\"${local.task_queue_ids}\"}[10m]))) / 1000 > ${var.alerts.task_delay_seconds}"
      duration                  = "600s"
      evaluation_interval       = "60s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Quota headroom -----------------------------------------------------------

resource "google_monitoring_alert_policy" "quota" {
  count                 = local.slo_on.quota_ratio ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.quota
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "A Compute Engine quota (vCPUs, a family vCPU quota, instances, in-use IP addresses or disk size) in a JobVM region is more than ${replace(format("%.2f", var.alerts.quota_ratio * 100), "/\\.?0+$/", "")}% used.",
      "**Do jobs stop?** Not yet. When the quota is full, new VMs fail and their jobs wait.",
      local.alert_first.quota,
      "**Then:** send a quota request (https://jobvm.dev/docs/quotas). This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "quota usage / limit >= ${var.alerts.quota_ratio}"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "${local.quota_usage} / on (quota_metric, location) ${local.quota_limit} >= ${var.alerts.quota_ratio}"
      duration                  = "600s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry]
}

# --- Capacity advice cache age ------------------------------------------------

resource "google_monitoring_alert_policy" "advice_age" {
  count                 = local.slo_on.advice_age_seconds && var.capacity_advice ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.advice_age
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The newest capacity advice of a region is older than ${var.alerts.advice_age_seconds} s.",
      "**Do jobs stop?** No. The launcher ignores old advice, so the zone order is not tuned.",
      local.alert_first.advice_age,
      "**Then:** read the error of the last refresh (https://jobvm.dev/docs/capacity-advice). This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "jobvm_capacity_advice_age_seconds > ${var.alerts.advice_age_seconds}"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "min by (region) (jobvm_capacity_advice_age_seconds{${local.install_sel}}) > ${var.alerts.advice_age_seconds}"
      duration                  = "600s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# --- Runner image age -----------------------------------------------------------

# jobvm_image_age_days{family} is the age of the newest image of each
# image family of the install plan (the controller reads the image
# creation time every 6 hours). An old image misses security updates and
# new tool versions.
resource "google_monitoring_alert_policy" "image_age" {
  count                 = local.slo_on.image_age_days ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.image_age
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The newest image of a runner image family is older than ${var.alerts.image_age_days} days. It misses security updates and new tool versions.",
      "**Do jobs stop?** No.",
      local.alert_first.image_age,
      "**Then:** read the age in the details of the check. The check can be green, because it warns only after 30 days. It shows the default images, not an image of `images`. Build the image again with the JobVM image build. To compare the image with the GitHub-hosted runner image, run the image drift check of the build. This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "jobvm_image_age_days > ${var.alerts.image_age_days}"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "max by (family) (jobvm_image_age_days{${local.install_sel}}) > ${var.alerts.image_age_days}"
      duration                  = "3600s"
      evaluation_interval       = "600s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# --- License state ------------------------------------------------------------

# jobvm_license_state{state} is 1 for the current state (valid, expired,
# none) and 0 for the others. Each controller instance reports it, so the
# alert stays on while the state is not valid. A clone suspicion and a
# failed refresh do not change the state: they come only as the event
# license.state (the policy license_events).
resource "google_monitoring_alert_policy" "license" {
  count                 = local.slo_on.license ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.license
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The license state is expired or none.",
      "**Do jobs stop?** No. ${local.alert_license_effect}",
      local.alert_first.license,
      "**Then:** renew the license (https://jobvm.dev/docs/license). This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "license state expired or none"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "max by (state) (jobvm_license_state{${local.install_sel}, state=~\"expired|none\"}) == 1"
      duration                  = "600s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# The events of the license lease. A separate policy: Cloud Monitoring
# accepts one PromQL condition in a policy, and the state condition above
# has a wait of 10 min that these events do not need.
resource "google_monitoring_alert_policy" "license_events" {
  count                 = local.slo_on.license ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.license_events
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The license server suspects a copied install, or the controller could not refresh the license lease 3 or more times in 1 day.",
      "**Do jobs stop?** No. ${local.alert_license_effect}",
      local.alert_first.license_events,
      "**Then:** read the license state (command: `jobvm license status${local.alert_cli}`). See https://jobvm.dev/docs/license. This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "clone_suspected in 1 h, or 3 or more refresh_error in 1 day"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "sum(increase(jobvm_events_total{${local.install_sel}, event=\"license.state\", reason=\"clone_suspected\"}[1h])) > 0 or sum(increase(jobvm_events_total{${local.install_sel}, event=\"license.state\", reason=\"refresh_error\"}[1d])) >= 3"
      duration                  = "0s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# --- Canary -------------------------------------------------------------------

# jobvm_canary_success{label} is 1 after a successful canary run and 0
# after a failed one. jobvm_canary_start_seconds{label} is a histogram of
# the time from the dispatch to the job start (canary.tf).
resource "google_monitoring_alert_policy" "canary" {
  count                 = local.canary_on && (local.slo_on.canary_failure_minutes || local.slo_on.canary_start_seconds) ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.canary
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "A canary job of JobVM failed, did not start, or started slowly. The canary runs in ${var.canary.repo} (${var.canary.workflow}) on the schedule `${var.canary.schedule}`.",
      "**Do jobs stop?** The canary is a test job. Your jobs can have the same problem.",
      local.alert_first.canary,
      "**Then:** open the workflow runs of the canary on GitHub and the dashboard \"${local.dashboard_prefix}SLOs\". This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  # One PromQL condition: Cloud Monitoring refuses a policy with more
  # than one (measured on 2026-12-14). "or" joins the rules of
  # local.canary_rules; the policy fires when one of them is true.
  conditions {
    display_name = join("; or ", keys(local.canary_rules))
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = join(" or ", [for q in values(local.canary_rules) : "(${q})"])
      duration                  = "0s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

locals {
  # The rules of the canary policy: display name => PromQL query.
  canary_minutes = try(var.alerts.canary_failure_minutes, 0)
  canary_rules = merge(
    local.slo_on.canary_failure_minutes ? {
      "no successful canary in ${local.canary_minutes} min"  = "max by (label) (max_over_time(jobvm_canary_success{${local.install_sel}}[${local.canary_minutes}m])) == 0"
      "no canary started in ${local.canary_minutes * 2} min" = "absent_over_time(jobvm_canary_start_seconds_count{${local.install_sel}}[${local.canary_minutes * 2}m])"
    } : {},
    local.slo_on.canary_start_seconds ? {
      "canary start p95 over 1 h > ${try(var.alerts.canary_start_seconds, 0)} s" = "histogram_quantile(0.95, sum by (le, label) (rate(jobvm_canary_start_seconds_bucket{${local.install_sel}}[1h]))) > ${try(var.alerts.canary_start_seconds, 0)}"
    } : {},
  )
}

# --- Launch brake and provisioning failures ----------------------------------

# jobvm_launch_brake_active is 1 while the launch brake is on: new VMs got
# no jobs from GitHub, so the controller starts few new VMs
# (the launch brake of the controller). job.provision_failed is a job that
# got no runner after all retries of the controller.
resource "google_monitoring_alert_policy" "provisioning" {
  count                 = local.slo_on.launch_brake || local.slo_on.provision_failures ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.provisioning
  combiner              = "OR"
  severity              = "ERROR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The launch brake is on (new runner VMs got no jobs from GitHub), or a job got no runner after all retries.",
      "**Do jobs stop?** Yes. A job with no runner does not start. While the brake is on, jobs start late.",
      local.alert_first.provisioning,
      "**Then:** for the brake, look at https://www.githubstatus.com. For a job with no runner, correct the reason (quota, capacity or permission) and run the job again. This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  # One PromQL condition: Cloud Monitoring refuses a policy with more
  # than one (measured on 2026-12-14). "or" joins the rules of
  # local.provisioning_rules; the policy fires when one of them is true.
  conditions {
    display_name = join("; or ", keys(local.provisioning_rules))
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = join(" or ", [for q in values(local.provisioning_rules) : "(${q})"])
      duration                  = "0s"
      evaluation_interval       = "60s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

locals {
  # The rules of the provisioning policy: display name => PromQL query.
  provisioning_rules = merge(
    local.slo_on.launch_brake ? {
      "launch brake on" = "max(jobvm_launch_brake_active{${local.install_sel}}) == 1"
    } : {},
    local.slo_on.provision_failures ? {
      "jobs with no runner after all retries in 1 h" = "sum(increase(jobvm_events_total{${local.install_sel}, event=\"job.provision_failed\"}[1h])) > 0"
    } : {},
  )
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
  display_name          = local.alert_titles.github_budget
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The GitHub budget guard skipped ${var.alerts.github_budget_skips} or more optional GitHub steps in 1 hour: the core rate limit of an owner is low.",
      "**Do jobs stop?** No. But the swap, the spare check and the free list do less work.",
      local.alert_first.github_budget,
      "**Then:** find what uses the rate limit of the owner. See the dashboard \"${local.dashboard_prefix}failures and preemptions\". This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "github.budget events in 1 h >= ${var.alerts.github_budget_skips}"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "sum(increase(jobvm_events_total{${local.install_sel}, event=\"github.budget\"}[1h])) >= ${var.alerts.github_budget_skips}"
      duration                  = "0s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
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
  display_name          = local.alert_titles.seal_rotation
  combiner              = "OR"
  severity              = "WARNING"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The seal key rotation of the serverless runners failed, or the controller cannot read the seal key secret and its key ring is older than one rotation period.",
      "**Do jobs stop?** Not now. The current ring stays good for one more period. After that, a serverless job can fail to open its JIT config.",
      local.alert_first.seal_rotation,
      "**Then:** check the rights of the controller on the secret ${var.name}-serverless-seal-key, and read the controller logs (message \"janitor: seal key rotation\" or \"seal key: the secret read fails\"). See https://jobvm.dev/docs/observability, \"SLOs and alerts\".",
    ])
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
