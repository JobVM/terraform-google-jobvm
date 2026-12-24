# --- Decision events: BigQuery sink ------------------------------------------
#
# The controller writes one JSON log line for each decision (the field
# jsonPayload.jobvm_event). See https://jobvm.dev/docs/events. Cloud Logging keeps them
# for its retention period. This optional sink also copies them to a
# BigQuery dataset in the install project, so that the operator can use
# SQL. Off by default.
#
# Permissions: the sink gets its own writer identity. Only that identity
# gets roles/bigquery.dataEditor, and only on this dataset. The controller
# gets no new role.

variable "events_bigquery" {
  description = "Copy the decision events of the controller (https://jobvm.dev/docs/events) to a BigQuery dataset <name>_events (\"-\" as \"_\") in the install project with a log sink. The sink writer identity gets roles/bigquery.dataEditor on that dataset only. Off by default."
  type        = bool
  default     = false
}

variable "events_bigquery_days" {
  description = "The table expiration of the events dataset in days (events_bigquery). 0: the tables do not expire."
  type        = number
  default     = 90
  validation {
    condition     = var.events_bigquery_days >= 0 && floor(var.events_bigquery_days) == var.events_bigquery_days
    error_message = "events_bigquery_days must be 0 (no expiration) or a positive whole number."
  }
}

variable "events_bigquery_location" {
  description = "The location of the events dataset (events_bigquery). Empty: the region of the install."
  type        = string
  default     = ""
}

# The actor setting of the events (https://jobvm.dev/docs/events, "Actor setting"): the
# GitHub login of a person in job.timeline, job.failure and run.state, and
# the operator name (details.by) of control.mode.
variable "insights_actor" {
  description = "The actor fields of the events job.timeline, job.failure and run.state, and the operator name of control.mode (https://jobvm.dev/docs/events). \"hash\" (default) writes \"hash:\" and 16 hex characters of a keyed hash of the login. One person has one value in this install, and the key is a random salt of this install. \"full\" writes the GitHub login. \"off\" writes no actor field. A login is personal data, and the insights bucket keeps it for insights_days."
  type        = string
  default     = "hash"
  validation {
    condition     = contains(["full", "hash", "off"], var.insights_actor)
    error_message = "insights_actor must be full, hash or off."
  }
}

# The key of the actor hash. A new value changes all hashes after it.
resource "random_id" "actor_salt" {
  byte_length = 16
}

# The origin value of the events and of the cost lines
# (https://jobvm.dev/docs/events, "Origin of an event"). The runner account
# can write a log entry with each field of an event, and Cloud Logging
# does not tell who wrote it. The controller puts this random value in its
# lines, and each reader asks for it. The runner account cannot read logs,
# the Cloud Run service or the Terraform state, so it does not know the
# value. To make a new value:
#   terraform apply -replace='module.jobvm.random_password.event_origin'
# It is not a random_id: each plan prints the ID of a random_id, and the
# ID is the value in base64. The log of a plan in CI then shows it.
resource "random_password" "event_origin" {
  length  = 32
  special = false
  upper   = false
}

# The lines of the older controller have no value. The readers of Cloud
# Logging accept a line with no value only when Cloud Logging received it
# before this time: 1 hour after the apply that made the value. The
# writer of an entry cannot set the receive time.
resource "time_offset" "event_origin" {
  offset_hours = 1
  # A change of "on" (an upgrade of an older controller_image) makes a new
  # start time.
  triggers = { origin = random_password.event_origin.result, on = tostring(local.event_origin_on) }
}

locals {
  # A controller older than 1.2.0 writes no origin value. When the tag of
  # controller_image is such a release, no reader asks for the value: else
  # the insights, the BigQuery sink and the egress e-mail get no data. The
  # version of a digest or of another tag is not known: then the readers
  # ask for the value (doctor check gcp.event-origin). No count depends on
  # this, because a plan does not always know controller_image.
  controller_image_release = try([for n in regex(":v?([0-9]+)\\.([0-9]+)\\.[0-9]+(?:@sha256:[0-9a-f]+)?$", var.controller_image) : tonumber(n)], [1, 2])
  event_origin_on          = local.controller_image_release[0] * 1000 + local.controller_image_release[1] >= 1002
  # The part of a log filter that selects the lines of the controller, with
  # " AND " before it.
  event_origin_and = local.event_origin_on ? " AND jsonPayload.jobvm_origin=\"${random_password.event_origin.result}\"" : ""
  events_dataset   = replace("${var.name}_events", "-", "_")
}

resource "google_bigquery_dataset" "events" {
  count                       = var.events_bigquery ? 1 : 0
  project                     = var.project_id
  dataset_id                  = local.events_dataset
  location                    = var.events_bigquery_location != "" ? var.events_bigquery_location : var.region
  description                 = "JobVM decision events of the install ${var.name} (https://jobvm.dev/docs/events)"
  default_table_expiration_ms = var.events_bigquery_days > 0 ? var.events_bigquery_days * 86400000 : null
  delete_contents_on_destroy  = false
  labels                      = { jobvm = "events", jobvm-install = var.name }
  depends_on                  = [google_project_service.apis]
}

resource "google_logging_project_sink" "events" {
  count       = var.events_bigquery ? 1 : 0
  project     = var.project_id
  name        = "${var.name}-events"
  description = "JobVM decision events of the install ${var.name} to BigQuery (https://jobvm.dev/docs/events)"
  destination = "bigquery.googleapis.com/projects/${var.project_id}/datasets/${google_bigquery_dataset.events[0].dataset_id}"
  filter      = "resource.type=\"cloud_run_revision\" AND jsonPayload.jobvm_event>=1 AND jsonPayload.install=\"${var.name}\"${local.event_origin_and}"

  # A sink of its own: the identity can write only to this dataset.
  unique_writer_identity = true
  bigquery_options {
    use_partitioned_tables = true
  }
  # First the controller that writes the origin value, then this filter.
  depends_on = [google_cloud_run_v2_service.run]
}

resource "google_bigquery_dataset_iam_member" "events_sink" {
  count      = var.events_bigquery ? 1 : 0
  project    = var.project_id
  dataset_id = google_bigquery_dataset.events[0].dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_logging_project_sink.events[0].writer_identity
}

output "events_dataset" {
  description = "The BigQuery dataset with the decision events (events_bigquery), as project.dataset; null when off."
  value       = var.events_bigquery ? "${var.project_id}.${google_bigquery_dataset.events[0].dataset_id}" : null
}
