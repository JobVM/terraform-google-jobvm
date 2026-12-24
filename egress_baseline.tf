# --- Egress baseline ------------------------------------------------------------
#
# A new egress destination of a workflow: a
# registrable domain that the jobs of a repository and a workflow
# connected to, and that none of the jobs of the last `runs` successful
# runs of the workflow on the default branch connected to. The data is
# the flow part of the job profile (ebpf_profiling flows, on by default).
#
# - The optimizer rule egress_baseline gives a finding (console page
#   Optimize, `jobvm optimize`; needs enable_console).
# - With alerts = true, the controller checks each job at its end and
#   publishes one message for each new domain to the Pub/Sub topic
#   <name>-egress-alerts. By default Terraform makes no subscription:
#   the customer decides how to act (a push to a chat, a ticket, a
#   function that stops a workflow).
# - egress_alert_email (optional): an e-mail notification channel and a
#   log-based alert policy on the event egress.alert. Cloud Monitoring
#   reads the controller log. The policy needs no Pub/Sub subscription
#   and no grant.
# - egress_alert_push_endpoint (optional): a push subscription on the
#   topic to an https endpoint, with an OIDC token of the service
#   account <name>-egress. The account has no roles.
#
# enabled = false turns the rule and the alerts off. With the alerts
# off, the two optional settings make nothing.

variable "egress_baseline" {
  description = "The egress baseline rule: a registrable domain that is new for a repository and workflow. enabled: the optimizer rule egress_baseline and the alerts. alerts: Terraform makes the Pub/Sub topic <name>-egress-alerts, and the controller publishes one message for each new domain at the job end. runs: the newest successful default-branch runs in the baseline. min_runs: the cold start (no finding and no alert before this many baseline runs). allow: domains that never count as new (\"example.com\" also allows its subdomains)."
  type = object({
    enabled  = optional(bool, true)
    alerts   = optional(bool, true)
    runs     = optional(number, 20)
    min_runs = optional(number, 5)
    allow    = optional(list(string), [])
  })
  default  = {}
  nullable = false
  validation {
    condition     = var.egress_baseline.runs >= 1 && var.egress_baseline.runs <= 1000 && floor(var.egress_baseline.runs) == var.egress_baseline.runs && var.egress_baseline.min_runs >= 1 && var.egress_baseline.min_runs <= var.egress_baseline.runs && floor(var.egress_baseline.min_runs) == var.egress_baseline.min_runs
    error_message = "egress_baseline.runs must be a whole number from 1 to 1000, and min_runs a whole number from 1 to runs."
  }
  validation {
    condition     = length(var.egress_baseline.allow) <= 200 && alltrue([for d in var.egress_baseline.allow : can(regex("^(\\*\\.)?[a-z0-9-]+(\\.[a-z0-9-]+)+$", d))])
    error_message = "egress_baseline.allow is a list of at most 200 lower-case domain names, for example \"corp.example.com\"."
  }
}

variable "egress_alert_email" {
  description = "An e-mail address for the egress baseline alerts. Terraform makes an e-mail notification channel and a log-based alert policy on the event egress.alert. At most one e-mail in 5 minutes. null: off. Needs egress_baseline.alerts."
  type        = string
  default     = null
  validation {
    condition     = var.egress_alert_email == null || (length(coalesce(var.egress_alert_email, "x")) <= 254 && can(regex("^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$", coalesce(var.egress_alert_email, "x"))))
    error_message = "egress_alert_email must be one e-mail address, for example \"ci-security@example.com\"."
  }
}

variable "egress_alert_push_endpoint" {
  description = "An https URL for the egress baseline alerts. Terraform makes the push subscription <name>-egress-push on the topic <name>-egress-alerts. Each request has an OIDC token of the service account <name>-egress, with the URL as the audience. null: off. Needs egress_baseline.alerts."
  type        = string
  default     = null
  validation {
    condition     = var.egress_alert_push_endpoint == null || (length(coalesce(var.egress_alert_push_endpoint, "x")) <= 2048 && can(regex("^https://[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*(:[0-9]{1,5})?(/[^\\s#]*)?$", coalesce(var.egress_alert_push_endpoint, "x"))))
    error_message = "egress_alert_push_endpoint must be an https URL with a host name, no spaces and no fragment, for example \"https://hooks.example.com/jobvm\"."
  }
}

locals {
  egress_alerts_on = var.egress_baseline.enabled && var.egress_baseline.alerts
  egress_email_on  = local.egress_alerts_on && var.egress_alert_email != null
  egress_push_on   = local.egress_alerts_on && var.egress_alert_push_endpoint != null
  # The controller env of this part (vendor_telemetry.tf).
  egress_baseline_env = {
    JOBVM_EGRESS_BASELINE          = tostring(var.egress_baseline.enabled)
    JOBVM_EGRESS_BASELINE_RUNS     = tostring(var.egress_baseline.runs)
    JOBVM_EGRESS_BASELINE_MIN_RUNS = tostring(var.egress_baseline.min_runs)
    JOBVM_EGRESS_BASELINE_ALLOW    = join(",", var.egress_baseline.allow)
    JOBVM_EGRESS_ALERT_TOPIC       = local.egress_alerts_on ? google_pubsub_topic.egress_alerts[0].id : ""
    # Only jobvm doctor reads this (gcp.egress-baseline): the e-mail
    # alert policy reads the alerts without a subscription.
    JOBVM_EGRESS_ALERT_POLICY = local.egress_email_on ? google_monitoring_alert_policy.egress_email[0].name : ""
  }
}

resource "google_project_service" "egress_alerts" {
  count              = local.egress_alerts_on ? 1 : 0
  project            = var.project_id
  service            = "pubsub.googleapis.com"
  disable_on_destroy = false
}

# The controller publishes the alerts here. Pub/Sub keeps a message for
# 7 days when no subscription takes it.
resource "google_pubsub_topic" "egress_alerts" {
  count                      = local.egress_alerts_on ? 1 : 0
  project                    = var.project_id
  name                       = "${var.name}-egress-alerts"
  message_retention_duration = "604800s"
  labels                     = { jobvm = "egress-alerts", jobvm-install = lower(var.name) }
  depends_on                 = [google_project_service.egress_alerts]
}

# Publish only: the controller cannot read, change or delete the topic.
resource "google_pubsub_topic_iam_member" "egress_alerts_publisher" {
  count   = local.egress_alerts_on ? 1 : 0
  project = var.project_id
  topic   = google_pubsub_topic.egress_alerts[0].name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${google_service_account.controller.email}"
}

# --- E-mail (egress_alert_email) ----------------------------------------------
#
# A log-based alert policy: Cloud Monitoring matches the log line of the
# event egress.alert (https://jobvm.dev/docs/events) and sends an e-mail. The filter has
# no service name: with tasks_service, the tasks service writes the line.
# This path needs no subscription, no function and no grant. The policy
# also matches the reason publish_failed, so an e-mail comes also when
# the Pub/Sub publish fails. Cloud Monitoring sends at most one
# notification in the notification_rate_limit period of the policy.

resource "google_project_service" "egress_email" {
  count              = local.egress_email_on ? 1 : 0
  project            = var.project_id
  service            = "monitoring.googleapis.com"
  disable_on_destroy = false
}

resource "google_monitoring_notification_channel" "egress_email" {
  count        = local.egress_email_on ? 1 : 0
  project      = var.project_id
  display_name = "JobVM egress alerts (${var.name})"
  type         = "email"
  labels = {
    email_address = var.egress_alert_email
  }
  depends_on = [google_project_service.egress_email]
}

# The e-mail text is markdown: the policy documentation documents no
# other mime type. The author of a pull request controls the workflow
# name and the job name, and the job picks the domains. So the template
# puts each value in a code span. Each label extractor keeps the value
# only up to the first backtick or control character (CR, LF, tab), so a
# value cannot close its code span or start a new line. A link or
# markdown in a value then does not render (review 2026-11-29 morning,
# finding 6). The log entry and the Pub/Sub message have the full values.
locals {
  egress_email_safe = "^([^`[:cntrl:]]*)"
}

resource "google_monitoring_alert_policy" "egress_email" {
  count                 = local.egress_email_on ? 1 : 0
  project               = var.project_id
  display_name          = "${local.dashboard_prefix}new egress domain"
  combiner              = "OR"
  notification_channels = [google_monitoring_notification_channel.egress_email[0].id]
  documentation {
    subject = "JobVM: new egress domain in $${log.extracted_label.repo}"
    content = join("\n\n", [
      "A job of `$${log.extracted_label.repo}` (workflow `$${log.extracted_label.workflow}`, job `$${log.extracted_label.job_name}`) connected to a domain that is not in the egress baseline: `$${log.extracted_label.domains}`.",
      "**Do jobs stop?** No. The baseline only reports a domain. It blocks no connection.",
      local.alert_first.egress_email,
      "**Then:** for an expected domain (a new dependency, registry or mirror), add it to `egress_baseline.allow`. For an unexpected domain, treat the job as a possible attack: read the flow file and the `job.security` events of the job, and rotate the secrets that the job could read. The log entry has the job and the profile folder.",
    ])
    mime_type = "text/markdown"
  }
  conditions {
    display_name = "event egress.alert"
    condition_matched_log {
      filter = "${join(" AND ", [
        "resource.type=\"cloud_run_revision\"",
        "jsonPayload.jobvm_event>=1",
        "jsonPayload.install=\"${var.name}\"",
        "jsonPayload.event=\"egress.alert\"",
      ])}${local.event_origin_and}"
      label_extractors = {
        repo     = "REGEXP_EXTRACT(jsonPayload.repo, \"${local.egress_email_safe}\")"
        workflow = "REGEXP_EXTRACT(jsonPayload.workflow, \"${local.egress_email_safe}\")"
        job_name = "REGEXP_EXTRACT(jsonPayload.job_name, \"${local.egress_email_safe}\")"
        domains  = "REGEXP_EXTRACT(jsonPayload.details.domain_list, \"${local.egress_email_safe}\")"
      }
    }
  }
  alert_strategy {
    notification_rate_limit {
      period = "300s"
    }
    auto_close = "1800s"
  }
  # The controller env has the policy name, so the policy cannot wait for
  # the controller. In the upgrade that adds the origin value, the e-mail
  # misses the alerts of the old revision (the Pub/Sub topic gets them).
  depends_on = [google_project_service.egress_email]
}

# --- Push (egress_alert_push_endpoint) ----------------------------------------
#
# The push subscription signs an OIDC token as the account <name>-egress.
# The endpoint checks the token: the issuer https://accounts.google.com,
# the email of the account (output egress_alert_push_service_account) and
# the audience (the endpoint URL). The account has no roles.

resource "google_service_account" "egress_push" {
  count        = local.egress_push_on ? 1 : 0
  project      = var.project_id
  account_id   = "${var.name}-egress"
  display_name = "JobVM egress alert push"
}

# The Pub/Sub service agent makes the OIDC tokens. The grant is on this
# one account only, not on the project.
resource "google_service_account_iam_member" "pubsub_signs_egress_push" {
  count              = local.egress_push_on ? 1 : 0
  service_account_id = google_service_account.egress_push[0].name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
  depends_on         = [google_project_service.egress_alerts]
}

resource "google_pubsub_subscription" "egress_push" {
  count                      = local.egress_push_on ? 1 : 0
  project                    = var.project_id
  name                       = "${var.name}-egress-push"
  topic                      = google_pubsub_topic.egress_alerts[0].id
  ack_deadline_seconds       = 60
  message_retention_duration = "604800s"
  labels                     = { jobvm = "egress-alerts", jobvm-install = lower(var.name) }
  expiration_policy {
    ttl = "" # never expires
  }
  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }
  push_config {
    push_endpoint = var.egress_alert_push_endpoint
    oidc_token {
      service_account_email = google_service_account.egress_push[0].email
      audience              = var.egress_alert_push_endpoint
    }
  }
  depends_on = [google_service_account_iam_member.pubsub_signs_egress_push]
}

output "egress_alert_push_service_account" {
  description = "The service account in the OIDC token of the egress alert push (egress_alert_push_endpoint); null when off. The endpoint accepts only a token with this email."
  value       = local.egress_push_on ? google_service_account.egress_push[0].email : null
}

output "egress_alert_topic" {
  description = "The Pub/Sub topic of the egress baseline alerts (egress_baseline.alerts); null when off. Set egress_alert_email or egress_alert_push_endpoint, or add a subscription, to act on the alerts."
  value       = local.egress_alerts_on ? google_pubsub_topic.egress_alerts[0].id : null
}
