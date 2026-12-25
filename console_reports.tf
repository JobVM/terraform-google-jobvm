# --- Open alerts and the summary of the week ----------------------------------
#
# The controller cannot read the alert policies and the notification
# channels: it has no role for them. Thus Terraform tells it which policies
# exist, their limits, and the number of notification channels. It never
# gives an address or a token of a channel.
# See https://jobvm.dev/docs/observability.

variable "weekly_report_webhook_secret" {
  description = "The name of a secret in Secret Manager that holds the address of a Slack incoming webhook (or of a service that accepts the same JSON). The controller then sends the summary of the last week to it each Monday. Give the name of the secret, never the address. You make the secret and give the controller account roles/secretmanager.secretAccessor on it. Empty (the default): off. Needs the console (enable_console or console_iap_members). See https://jobvm.dev/docs/observability."
  type        = string
  default     = ""
  nullable    = false
  validation {
    condition     = can(regex("^([A-Za-z0-9_-]{1,255}|projects/[A-Za-z0-9:._-]+/secrets/[A-Za-z0-9_-]{1,255})?$", var.weekly_report_webhook_secret))
    error_message = "weekly_report_webhook_secret must be the name of a secret, or projects/PROJECT/secrets/NAME. Do not put the webhook address here."
  }
  validation {
    condition     = var.weekly_report_webhook_secret == "" || var.enable_console || length(var.console_iap_members) > 0
    error_message = "weekly_report_webhook_secret needs the console: set enable_console = true or console_iap_members."
  }
}

locals {
  # The policies that exist, with the names of alert_steps (alert_texts.tf).
  # The conditions are the count conditions of the policies. A test
  # compares them.
  alert_policies = sort([for name, on in {
    no_capacity        = local.alerts_on && try(var.alerts.no_capacity_count, 0) > 0
    launch_errors      = local.alerts_on && try(var.alerts.launch_error_ratio, 0) > 0
    spend_check_errors = local.alerts_on && try(var.alerts.spend_check_errors, 0) > 0
    no_webhook         = local.alerts_on && try(var.alerts.no_webhook_hours, 0) > 0
    queue_start        = local.slo_on.queue_start_p95_seconds
    queue_start_burn   = local.slo_on.queue_start_p95_seconds
    infra_failures     = local.slo_on.infra_success_target
    zombies            = local.slo_on.zombie_ratio
    task_delay         = local.slo_on.task_delay_seconds
    quota              = local.slo_on.quota_ratio
    advice_age         = local.slo_on.advice_age_seconds && var.capacity_advice
    image_age          = local.slo_on.image_age_days
    license            = local.slo_on.license
    license_events     = local.slo_on.license
    canary             = local.canary_on && (local.slo_on.canary_failure_minutes || local.slo_on.canary_start_seconds)
    provisioning       = local.slo_on.launch_brake || local.slo_on.provision_failures
    github_budget      = local.slo_on.github_budget_skips
    seal_rotation      = local.slo_on.seal_rotation && local.serverless && var.serverless_seal_rotation
    egress_email       = local.egress_email_on
  } : name if on])

  console_reports_env = local.console_on ? merge({
    JOBVM_ALERT_FACTS = jsonencode({
      policies = local.alert_policies
      # The number of channels, never an address.
      channels = length(var.alert_emails) + length(var.alert_notification_channels) + (nonsensitive(var.alert_slack != null) ? 1 : 0)
      # The limits. null: no policy, so the page uses the default limits.
      limits = var.alerts
    })
    }, var.weekly_report_webhook_secret == "" ? {} : {
    JOBVM_WEEKLY_WEBHOOK_SECRET = var.weekly_report_webhook_secret
  }) : {}
}
