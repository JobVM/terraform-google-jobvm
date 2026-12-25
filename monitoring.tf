# --- Observability ----------------------------------------------------------
#
# Telemetry, dashboards and alert policies. See https://jobvm.dev/docs/observability.
# The variables of this part are in this file.

variable "telemetry" {
  description = "Controller telemetry: \"auto\" (OTLP when OTEL_EXPORTER_OTLP_* is set, else Google Cloud), \"gcp\", \"otlp\" or \"off\"."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "gcp", "otlp", "off"], var.telemetry)
    error_message = "telemetry must be auto, gcp, otlp or off."
  }
}

variable "vm_telemetry" {
  description = "VM telemetry (job timeline, host metrics, cache metrics, eBPF spans and metrics) through the collector on each VM (vm_collector): \"gcp\" (default since 2026-11-23; to Google Cloud with the runner service account), \"off\", \"otlp\" (to vm_otlp_endpoint) or \"both\" (gcp and otlp). The label extras=no-telemetry turns it off for one job. Needs the JobVM image. Cost: https://jobvm.dev/docs/telemetry-cost."
  type        = string
  default     = "gcp"
  validation {
    condition     = contains(["off", "gcp", "otlp", "both"], var.vm_telemetry)
    error_message = "vm_telemetry must be off, gcp, otlp or both."
  }
}

variable "vm_otlp_endpoint" {
  description = "The OTLP/HTTP base URL for vm_telemetry = \"otlp\" or \"both\", for example a collector gateway in the VPC: http://10.0.0.5:4318. Headers: vm_otlp_headers_secret."
  type        = string
  default     = ""
}

variable "enable_dashboards" {
  description = "Create the Cloud Monitoring dashboards from the dashboards folder of the module."
  type        = bool
  default     = true
}

variable "dashboards_update" {
  description = "Replace each Cloud Monitoring dashboard of JobVM when a module version changes its panels. false (default): Terraform creates each dashboard once and then keeps it, also with your edits in the console. true: an apply after a module upgrade deletes the changed dashboards and creates them again with the new panels; your console edits of these dashboards are lost. Copy a dashboard in the console before you edit it."
  type        = bool
  default     = false
}

variable "alerts" {
  description = "Alert policies. null: no policies. {}: all policies with the default values. A number field set to 0 or a bool field set to false turns off that policy alone. queue_start_target and infra_failure_classes are settings of a policy, not switches. See https://jobvm.dev/docs/observability."
  type = object({
    # Launches that found no capacity in all zones, in 10 minutes.
    no_capacity_count = optional(number, 1)
    # The share of failed launches in 15 minutes (0 to 1).
    launch_error_ratio = optional(number, 0.2)
    # No webhook in this number of hours while JobVM VMs exist.
    no_webhook_hours = optional(number, 3)
    # Launch checks in 15 minutes that could not read the spend state.
    # The spend limits and the budget stop fail open for those jobs.
    spend_check_errors = optional(number, 1)

    # SLOs and alerts (slo.tf, https://jobvm.dev/docs/observability "SLOs and alerts").
    # Queue to start (GitHub created_at to started_at): the p95 limit in
    # seconds. It must be a bucket bound of jobvm_job_queue_duration_seconds.
    # The SLO: queue_start_target of all jobs start within this time.
    queue_start_p95_seconds = optional(number, 120)
    queue_start_target      = optional(number, 0.95)
    # The share of jobs that do not fail because of the infrastructure
    # (jobvm_job_failures_total with a class in infra_failure_classes).
    infra_success_target  = optional(number, 0.99)
    infra_failure_classes = optional(string, "runner_lost|preempted|vm_never_started|boot_failure|oom_kill|disk_full|network_github|max_hours")
    # The share of deleted VMs that were zombies (no_runner, runner_idle) in 1 hour.
    zombie_ratio = optional(number, 0.05)
    # The p95 delay of the Cloud Tasks attempts (seconds late), for 10 minutes.
    task_delay_seconds = optional(number, 120)
    # The Compute Engine quota use per region (0 to 1): a warning.
    quota_ratio = optional(number, 0.8)
    # The age of the capacity advice cache in seconds: a warning.
    advice_age_seconds = optional(number, 1800)
    # A license state other than valid: a warning.
    license = optional(bool, true)
    # The canary (canary.tf): no successful canary of a label in this
    # number of minutes, and the p95 canary start limit in seconds.
    canary_failure_minutes = optional(number, 30)
    canary_start_seconds   = optional(number, 180)
    # The age in days of the newest image of a runner image family of the
    # install plan (jobvm_image_age_days): a warning.
    image_age_days = optional(number, 14)
    # The launch brake is on: new VMs got no jobs from GitHub
    # (jobvm_launch_brake_active, https://jobvm.dev/docs/architecture "Launch brake").
    launch_brake = optional(bool, true)
    # A job got no runner after all retries (the event
    # job.provision_failed, https://jobvm.dev/docs/architecture "Provisioning failures").
    provision_failures = optional(bool, true)
    # The GitHub budget guard skipped this number of optional GitHub
    # steps or more in 1 hour (the event github.budget): a warning.
    github_budget_skips = optional(number, 20)
    # The seal key rotation of the serverless runners failed, or the
    # key ring is older than one rotation period (warning log lines of
    # the controller): a warning. Only with serverless_seal_rotation.
    seal_rotation = optional(bool, true)
  })
  default = null
  # The off rule: a number field set to 0, or a bool field set to false,
  # turns off its policy. A field set to null gets the default value
  # (optional with a default), so null does not turn a policy off.
  # The try() calls accept alerts = null.
  validation {
    condition     = contains([0, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 300, 600, 1200, 1800, 3600], try(var.alerts.queue_start_p95_seconds, 0))
    error_message = "alerts.queue_start_p95_seconds must be 0 (off) or a bucket bound of jobvm_job_queue_duration_seconds: 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 300, 600, 1200, 1800 or 3600."
  }
  validation {
    condition     = try(var.alerts.queue_start_target, 0.5) > 0 && try(var.alerts.queue_start_target, 0.5) < 1
    error_message = "alerts.queue_start_target must be more than 0 and less than 1. To turn off the job start policy, set queue_start_p95_seconds = 0."
  }
  validation {
    condition     = try(var.alerts.infra_success_target, 0) >= 0 && try(var.alerts.infra_success_target, 0) < 1
    error_message = "alerts.infra_success_target must be 0 (off), or more than 0 and less than 1."
  }
  validation {
    condition     = alltrue([for k in ["launch_error_ratio", "zombie_ratio", "quota_ratio"] : try(var.alerts[k], 0) >= 0 && try(var.alerts[k], 0) <= 1])
    error_message = "alerts.launch_error_ratio, alerts.zombie_ratio and alerts.quota_ratio must be 0 (off) or a ratio more than 0 and at most 1."
  }
  validation {
    condition     = alltrue([for k in ["no_capacity_count", "spend_check_errors", "no_webhook_hours", "canary_failure_minutes", "github_budget_skips"] : try(var.alerts[k], 0) >= 0 && try(floor(var.alerts[k]) == var.alerts[k], true)])
    error_message = "alerts.no_capacity_count, alerts.spend_check_errors, alerts.no_webhook_hours, alerts.canary_failure_minutes and alerts.github_budget_skips must be 0 (off) or a whole number more than 0."
  }
  validation {
    condition     = alltrue([for k in ["task_delay_seconds", "advice_age_seconds", "canary_start_seconds", "image_age_days"] : try(var.alerts[k], 0) >= 0])
    error_message = "alerts.task_delay_seconds, alerts.advice_age_seconds, alerts.canary_start_seconds and alerts.image_age_days must be 0 (off) or more than 0."
  }
  validation {
    condition     = try(var.alerts.infra_failure_classes, "x") != ""
    error_message = "alerts.infra_failure_classes must not be empty. To turn off the infrastructure failure policy, set infra_success_target = 0."
  }
}

variable "alert_notification_channels" {
  description = "Notification channels that exist already (IDs projects/P/notificationChannels/N, for example PagerDuty or a webhook) for all JobVM alert policies, in addition to alert_emails and alert_slack."
  type        = list(string)
  default     = []
}

variable "alert_emails" {
  description = "E-mail addresses for the alert notifications."
  type        = list(string)
  default     = []
}

variable "alert_slack" {
  description = "A Slack channel for the alert notifications. The auth token comes from the Google Cloud Slack app."
  type = object({
    channel_name = string # for example "#ci-alerts"
    auth_token   = string
  })
  default   = null
  sensitive = true
}

variable "budget" {
  description = "A monthly budget for the project with alerts at 50, 90 and 100 percent (alerts only, no stop). Needs the billing account ID and billing.budgets.create on it. budget_amount (spend.tf) adds the budget stop to the same budget and overrides amount and currency."
  type = object({
    billing_account = string
    amount          = number
    currency        = optional(string, "USD")
  })
  default = null
}

locals {
  telemetry_on = var.telemetry != "off" || contains(["gcp", "both"], var.vm_telemetry)
  alerts_on    = var.alerts != null
  # The dashboard files are in the module folder, so that the module works
  # also as its own repository (no path outside path.module).
  dashboard_files = var.enable_dashboards ? fileset("${path.module}/dashboards", "*.json") : []
  # The display name prefix of the dashboards. The default install keeps
  # "JobVM: ". Another install gets "JobVM (NAME): ", so that a second
  # install in one project does not give dashboards with the same names
  # (a test of the onboarding steps found the problem).
  dashboard_prefix = var.name == "jobvm" ? "JobVM: " : "JobVM (${var.name}): "
  dashboards       = { for f in local.dashboard_files : f => jsondecode(file("${path.module}/dashboards/${f}")) }

  # The dashboards select the data of this install only. The
  # files of dashboards/gen.py have no install name. Terraform adds the
  # label matcher install_sel (slo.tf) to each selector of a controller
  # metric, and vm_install_sel to each selector of the Compute Engine
  # uptime metric of the runner VMs.
  #
  # dashboard_vm_metrics matches the names of the metrics of the VMs, the
  # cache server and the egress gateways (https://jobvm.dev/docs/observability, "Metric
  # catalog"). They have no install label. Each other jobvm_ metric is a
  # controller metric.
  dashboard_vm_metrics = "^jobvm_(gateway_|cache_(block_lists|bytes|download_bytes|download_stall_restarts|lookups|restore_milliseconds|restores|saves|tool_|type_lookups|upload_bytes)|vm_(phase_seconds|cpu_|memory_|load1|disk_|filesystem_|network_|container_))"
  dashboard_queries = toset(flatten([for d in values(local.dashboards) : [
    for t in d.mosaicLayout.tiles : [for ds in t.widget.xyChart.dataSets : ds.timeSeriesQuery.prometheusQuery]
  ]]))
  # The controller metric names of each query, as a regex alternation.
  dashboard_ctl_names = { for q in local.dashboard_queries : q => join("|", [
    for n in distinct(regexall("jobvm_[a-z0-9_]+", q)) : n if n != "jobvm_install" && !can(regex(local.dashboard_vm_metrics, n))
  ]) }
  # Each query with the matchers of this install: NAME{...} gets
  # NAME{install_sel, ...}, and a bare NAME gets NAME{install_sel}.
  dashboard_install_query = { for q, alt in local.dashboard_ctl_names : q => replace(
    alt == "" ? q : replace(
      replace(q, "/\\b(${alt})\\{/", "$${1}{${local.install_sel}, "),
      "/\\b(${alt})([\\[) ]|$)/", "$${1}{${local.install_sel}}$${2}"
    ),
    "metadata_user_jobvm=\"runner\"", "metadata_user_jobvm=\"runner\", ${local.vm_install_sel}"
  ) }
  notification_channels = concat(
    [for c in google_monitoring_notification_channel.email : c.id],
    [for c in google_monitoring_notification_channel.slack : c.id],
    var.alert_notification_channels,
  )
}

resource "google_project_service" "telemetry" {
  for_each           = local.telemetry_on ? toset(["telemetry.googleapis.com", "monitoring.googleapis.com", "cloudtrace.googleapis.com"]) : toset([])
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# The controller writes traces and metrics with OTLP.
resource "google_project_iam_member" "controller_telemetry" {
  for_each = var.telemetry != "off" ? toset(["roles/telemetry.tracesWriter", "roles/monitoring.metricWriter"]) : toset([])
  project  = var.project_id
  role     = each.value
  member   = "serviceAccount:${google_service_account.controller.email}"
}

# The collector on each VM writes with the runner identity. The runner
# account has roles/monitoring.metricWriter already (main.tf).
resource "google_project_iam_member" "runner_telemetry" {
  count   = contains(["gcp", "both"], var.vm_telemetry) ? 1 : 0
  project = var.project_id
  role    = "roles/telemetry.tracesWriter"
  member  = "serviceAccount:${google_service_account.runner.email}"
}

locals {
  # The JSON of each dashboard of this install.
  dashboard_json = { for f in local.dashboard_files : f => jsonencode(merge(local.dashboards[f], {
    displayName = replace(local.dashboards[f].displayName, "/^JobVM: /", local.dashboard_prefix)
    # The queries of this install (dashboard_install_query).
    mosaicLayout = merge(local.dashboards[f].mosaicLayout, {
      tiles = [for t in local.dashboards[f].mosaicLayout.tiles : merge(t, {
        widget = merge(t.widget, {
          xyChart = merge(t.widget.xyChart, {
            dataSets = [for ds in t.widget.xyChart.dataSets : merge(ds, {
              timeSeriesQuery = merge(ds.timeSeriesQuery, {
                prometheusQuery = local.dashboard_install_query[ds.timeSeriesQuery.prometheusQuery]
              })
            })]
          })
        })
      })]
    })
  })) }
}

resource "google_monitoring_dashboard" "jobvm" {
  # The key is the file name. With dashboards_update = true, the key has
  # the first 12 hex digits of the hash of the dashboard JSON too: a
  # module version with other panels gives a new key, and Terraform
  # creates the new dashboard and deletes the old one. With false (the
  # default), the key and the dashboard stay. A replace_triggered_by
  # trigger cannot do this: the first create of the trigger resource
  # replaces each dashboard of an existing install (a plan with OpenTofu 1.13).
  for_each       = { for f in local.dashboard_files : (var.dashboards_update ? "${f}@${substr(sha256(local.dashboard_json[f]), 0, 12)}" : f) => f }
  project        = var.project_id
  dashboard_json = local.dashboard_json[each.value]
  depends_on     = [google_project_service.apis]
  lifecycle {
    # The console adds fields (for example etag) to the stored JSON, and a
    # user can edit a dashboard: an in-place diff would not stop.
    ignore_changes = [dashboard_json]
  }
}

# --- Notification channels ----------------------------------------------------

resource "google_monitoring_notification_channel" "email" {
  for_each     = toset(var.alert_emails)
  project      = var.project_id
  display_name = "JobVM alerts: ${each.value}"
  type         = "email"
  labels = {
    email_address = each.value
  }
}

resource "google_monitoring_notification_channel" "slack" {
  count        = var.alert_slack != null ? 1 : 0
  project      = var.project_id
  display_name = "JobVM alerts: Slack"
  type         = "slack"
  labels = {
    channel_name = var.alert_slack.channel_name
  }
  sensitive_labels {
    auth_token = var.alert_slack.auth_token
  }
}

# --- Alert policies -----------------------------------------------------------

resource "google_monitoring_alert_policy" "no_capacity" {
  count                 = local.alerts_on && try(var.alerts.no_capacity_count, 0) > 0 ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.no_capacity
  combiner              = "OR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "JobVM found no spot or on-demand capacity in all zones for a job.",
      "**Do jobs stop?** The job waits. JobVM tries the launch again.",
      local.alert_first.no_capacity,
      "**Then:** add zones, allow `fallback=true`, or use another machine family. See the dashboard \"${local.dashboard_prefix}failures and preemptions\". This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "jobvm_launches_total{outcome=\"no_capacity\"}"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "sum(increase(jobvm_launches_total{${local.install_sel}, outcome=\"no_capacity\"}[10m])) >= ${var.alerts.no_capacity_count}"
      duration                  = "0s"
      evaluation_interval       = "60s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

resource "google_monitoring_alert_policy" "launch_errors" {
  count                 = local.alerts_on && try(var.alerts.launch_error_ratio, 0) > 0 ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.launch_errors
  combiner              = "OR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "More than ${var.alerts.launch_error_ratio * 100} percent of the launch tasks failed in 15 minutes.",
      "**Do jobs stop?** Jobs start late. JobVM tries a failed launch again.",
      local.alert_first.launch_errors,
      "**Then:** correct the reason that most VM starts have. The controller logs have more data (severity>=ERROR, message \"task: failure\"). This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "failed VM starts / all VM starts"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "sum(rate(jobvm_launches_total{${local.install_sel}, outcome!=\"ok\"}[15m])) / sum(rate(jobvm_launches_total{${local.install_sel}}[15m])) > ${var.alerts.launch_error_ratio}"
      duration                  = "300s"
      evaluation_interval       = "60s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# The spend limits and the budget stop fail open on a store error
# (a decision of a security review). This alert tells the operator that
# jobs ran without these checks.
resource "google_monitoring_alert_policy" "spend_check_errors" {
  count                 = local.alerts_on && try(var.alerts.spend_check_errors, 0) > 0 ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.spend_check_errors
  combiner              = "OR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "The controller could not use the state store for ${var.alerts.spend_check_errors} or more spend checks in 15 minutes: the spend limits, the budget stop, or the caps `max_vms` and `max_vcpus`.",
      "**Do jobs stop?** No. But some jobs can start over a limit. A spend limit does not apply to a job when its check fails. The budget stop keeps its last known state. The caps count only the VM list and the launches of one controller instance.",
      local.alert_first.spend_check_errors,
      "**Then:** read the controller logs (message \"spend: cannot read\" or \"caps: the state store failed\") and check the state store. This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "jobvm_spend_check_errors_total"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "sum(increase(jobvm_spend_check_errors_total{${local.install_sel}}[15m])) >= ${var.alerts.spend_check_errors}"
      duration                  = "0s"
      evaluation_interval       = "60s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# The Compute Engine uptime metric works also when the controller sends
# nothing (for example when GitHub sends no webhooks and Cloud Run scaled
# to zero). An absent webhook metric makes the condition true. The uptime
# selector has the VM label jobvm-install (vm_install_sel, slo.tf): the
# VMs of another install in the project do not count.
resource "google_monitoring_alert_policy" "no_webhook" {
  count                 = local.alerts_on && try(var.alerts.no_webhook_hours, 0) > 0 ? 1 : 0
  project               = var.project_id
  display_name          = local.alert_titles.no_webhook
  combiner              = "OR"
  notification_channels = local.notification_channels
  documentation {
    content = join("\n\n", [
      "JobVM VMs exist, but the controller got no webhook in ${var.alerts.no_webhook_hours} hours.",
      "**Do jobs stop?** Running jobs continue. New jobs can start late or not start. If no workflow started in this time, this alert is normal.",
      local.alert_first.no_webhook,
      "**Then:** check the webhook deliveries of the GitHub App and the Cloud Run service. This alert closes by itself when the cause is gone.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "JobVM VMs exist and jobvm_webhooks_total did not grow"
    condition_prometheus_query_language {
      disable_metric_validation = true
      query                     = "count(compute_googleapis_com:instance_uptime{monitored_resource=\"gce_instance\", metadata_user_jobvm=\"runner\", ${local.vm_install_sel}}) > 0 unless on() sum(increase(jobvm_webhooks_total{${local.install_sel}, event=\"workflow_job\"}[${var.alerts.no_webhook_hours}h])) > 0"
      duration                  = "600s"
      evaluation_interval       = "300s"
    }
  }
  depends_on = [google_project_service.telemetry, time_sleep.alert_metrics]
}

# --- Budget -------------------------------------------------------------------

# One budget for the alerts (var.budget) and the budget stop
# (budget_amount, spend.tf). With the stop, the budget also publishes to
# the Pub/Sub topic of spend.tf.
resource "google_billing_budget" "jobvm" {
  count           = local.budget_on ? 1 : 0
  billing_account = local.budget_account
  display_name    = substr(var.name == "jobvm" ? "JobVM ${var.project_id}" : "JobVM ${var.name} ${var.project_id}", 0, 60)
  budget_filter {
    projects = ["projects/${data.google_project.this.number}"]
  }
  amount {
    specified_amount {
      currency_code = local.budget_currency
      units         = tostring(floor(local.budget_value))
    }
  }
  dynamic "threshold_rules" {
    for_each = local.budget_thresholds
    content {
      threshold_percent = threshold_rules.value
    }
  }
  all_updates_rule {
    # A budget accepts at most 5 channels.
    monitoring_notification_channels = slice(local.notification_channels, 0, min(5, length(local.notification_channels)))
    disable_default_iam_recipients   = length(local.notification_channels) > 0
    pubsub_topic                     = local.budget_stop ? google_pubsub_topic.budget[0].id : null
    schema_version                   = local.budget_stop ? "1.0" : null
  }
  lifecycle {
    precondition {
      condition     = local.budget_account != ""
      error_message = "budget_amount needs budget_billing_account (or var.budget.billing_account)."
    }
  }
  depends_on = [google_pubsub_topic_iam_member.budget_publisher]
}
