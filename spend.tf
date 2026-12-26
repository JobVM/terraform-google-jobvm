# --- Spend controls -------------------------------------------------------------
#
# Spend limits, concurrency caps and the budget stop. See
# https://jobvm.dev/docs/spend-controls. The variables of this part are in this file.
#
# The spend limits and the caps are settings of the controller. They need
# no extra permission.
#
# The budget stop (budget_amount > 0) creates a Cloud Billing budget with
# Pub/Sub notifications. The person who runs terraform apply needs
# roles/billing.costsManager (or roles/billing.admin) on the billing
# account. A project owner without a billing role cannot apply it.

variable "spend_limit_daily_usd" {
  description = "Refuse new jobs when the estimated spend of the UTC day reaches this amount in USD (list price x VM life, from the controller estimates). Running jobs continue. 0 is off. See https://jobvm.dev/docs/spend-controls."
  type        = number
  default     = 0
  validation {
    condition     = var.spend_limit_daily_usd >= 0
    error_message = "spend_limit_daily_usd must be 0 (off) or more."
  }
}

variable "spend_limit_monthly_usd" {
  description = "Refuse new jobs when the estimated spend of the UTC month reaches this amount in USD. Running jobs continue. 0 is off."
  type        = number
  default     = 0
  validation {
    condition     = var.spend_limit_monthly_usd >= 0
    error_message = "spend_limit_monthly_usd must be 0 (off) or more."
  }
}

variable "spend_limit_owners" {
  description = "A monthly limit in USD per GitHub owner (organization or user), for example { acme = 200 }. A job of that owner is refused when the estimated spend of the owner in the UTC month reaches the limit. Owners without an entry have only the install limits."
  type        = map(number)
  default     = {}
  validation {
    condition     = alltrue([for v in values(var.spend_limit_owners) : v > 0])
    error_message = "Each value of spend_limit_owners must be more than 0."
  }
}

variable "spend_soft_percent" {
  description = "The controller logs one warning when a spend limit reaches this percent (once for each limit and period)."
  type        = number
  default     = 80
  validation {
    condition     = var.spend_soft_percent >= 1 && var.spend_soft_percent < 100
    error_message = "spend_soft_percent must be from 1 to 99."
  }
}

variable "max_vms" {
  description = "The maximum number of live runner VMs of this install (all fleets, warm pool VMs that a job took, fail runners). A job over the cap waits in the queue; it does not fail. The cap also holds when many jobs start at the same time. A fail runner can go over it. When a zone gives no answer, the VMs in that zone can also go over it. 0 is no cap and adds no time to a launch."
  type        = number
  default     = 0
  validation {
    condition     = var.max_vms >= 0
    error_message = "max_vms must be 0 (no cap) or more."
  }
}

variable "max_vcpus" {
  description = "The maximum sum of vCPUs of the live runner VMs of this install. A job over the cap waits in the queue. The cap also holds when many jobs start at the same time. A job that alone asks for more vCPUs fails with the reason. 0 is no cap. Keep it under the regional CPU quota."
  type        = number
  default     = 0
  validation {
    condition     = var.max_vcpus >= 0
    error_message = "max_vcpus must be 0 (no cap) or more."
  }
}

variable "budget_amount" {
  description = "The budget stop: a monthly Cloud Billing budget for the project, in budget_currency. When the actual cost reaches budget_stop_percent, the controller refuses new jobs until the next budget month or jobvm spend resume. 0 is off. Needs budget_billing_account, and roles/billing.costsManager on the billing account for the person who applies."
  type        = number
  default     = 0
  validation {
    condition     = var.budget_amount >= 0
    error_message = "budget_amount must be 0 (off) or more."
  }
}

variable "budget_billing_account" {
  description = "The billing account ID of the project (for example 01D4EE-079462-DFD6EC) for budget_amount. Empty: the billing_account of var.budget."
  type        = string
  default     = ""
}

variable "budget_currency" {
  description = "The currency of budget_amount. It must be the currency of the billing account."
  type        = string
  default     = "USD"
}

variable "budget_stop_percent" {
  description = "The percent of budget_amount (actual cost, not forecast) that stops new jobs."
  type        = number
  default     = 100
  validation {
    condition     = var.budget_stop_percent > 0
    error_message = "budget_stop_percent must be more than 0."
  }
}

locals {
  budget_stop     = var.budget_amount > 0
  budget_on       = local.budget_stop || var.budget != null
  budget_account  = var.budget_billing_account != "" ? var.budget_billing_account : try(var.budget.billing_account, "")
  budget_value    = local.budget_stop ? var.budget_amount : try(var.budget.amount, 0)
  budget_currency = local.budget_stop ? var.budget_currency : try(var.budget.currency, "USD")
  budget_thresholds = distinct(concat([0.5, 0.9, 1.0],
  local.budget_stop ? [var.budget_stop_percent / 100] : []))
  controller_url = "https://${var.name}-controller-${data.google_project.this.number}.${var.region}.run.app"
  # The controller env of this part (main.tf).
  spend_env = {
    JOBVM_SPEND_LIMIT_DAILY_USD   = tostring(var.spend_limit_daily_usd)
    JOBVM_SPEND_LIMIT_MONTHLY_USD = tostring(var.spend_limit_monthly_usd)
    JOBVM_SPEND_LIMIT_OWNERS      = join(",", [for k in sort(keys(var.spend_limit_owners)) : "${lower(k)}=${var.spend_limit_owners[k]}"])
    JOBVM_SPEND_SOFT_PERCENT      = tostring(var.spend_soft_percent)
    JOBVM_MAX_VMS                 = tostring(var.max_vms)
    JOBVM_MAX_VCPUS               = tostring(var.max_vcpus)
    JOBVM_BUDGET_STOP_PERCENT     = tostring(var.budget_stop_percent)
    # Only with the budget stop. The controller reads JOBVM_BUDGET_PUSH_SA
    # and JOBVM_BUDGET_ID; jobvm doctor reads JOBVM_BUDGET_SUBSCRIPTION.
    JOBVM_BUDGET_PUSH_SA      = local.budget_stop ? google_service_account.budget_push[0].email : ""
    JOBVM_BUDGET_SUBSCRIPTION = local.budget_stop ? google_pubsub_subscription.budget[0].id : ""
    JOBVM_BUDGET_ID           = local.budget_stop ? google_billing_budget.jobvm[0].name : ""
  }
}

resource "google_project_service" "spend" {
  for_each           = local.budget_stop ? toset(["pubsub.googleapis.com", "billingbudgets.googleapis.com"]) : toset([])
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# Cloud Billing publishes the budget notifications to this topic.
resource "google_pubsub_topic" "budget" {
  count                      = local.budget_stop ? 1 : 0
  project                    = var.project_id
  name                       = "${var.name}-budget"
  message_retention_duration = "86400s"
  depends_on                 = [google_project_service.spend]
}

# The Cloud Billing service account publishes the notifications. The
# budget API adds this grant too when the caller can set the topic policy.
resource "google_pubsub_topic_iam_member" "budget_publisher" {
  count   = local.budget_stop ? 1 : 0
  project = var.project_id
  topic   = google_pubsub_topic.budget[0].name
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:billing-budget-alert@system.gserviceaccount.com"
}

# The push subscription signs its OIDC token as this account. The
# controller accepts POST /budget only with a token of this account
# (providers/gcp/budget.go). The account has no roles.
resource "google_service_account" "budget_push" {
  count        = local.budget_stop ? 1 : 0
  project      = var.project_id
  account_id   = "${var.name}-budget"
  display_name = "JobVM budget notification push"
}

# The Pub/Sub service agent makes the OIDC tokens of the push subscription.
resource "google_service_account_iam_member" "pubsub_signs_budget_push" {
  count              = local.budget_stop ? 1 : 0
  service_account_id = google_service_account.budget_push[0].name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
  depends_on         = [google_project_service.spend]
}

resource "google_pubsub_subscription" "budget" {
  count                      = local.budget_stop ? 1 : 0
  project                    = var.project_id
  name                       = "${var.name}-budget-push"
  topic                      = google_pubsub_topic.budget[0].id
  ack_deadline_seconds       = 60
  message_retention_duration = "86400s"
  expiration_policy {
    ttl = "" # never expires
  }
  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }
  push_config {
    push_endpoint = "${local.controller_url}/budget"
    oidc_token {
      service_account_email = google_service_account.budget_push[0].email
      audience              = local.controller_url
    }
  }
  depends_on = [google_service_account_iam_member.pubsub_signs_budget_push]
}
