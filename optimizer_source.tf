# --- Data source of the optimizer rules ------------------------------------------
#
# The optimizer rules (https://jobvm.dev/docs/optimize, console page Optimize; needs
# enable_console) read the decision events of 14 days. Two sources give
# the same facts:
#
# - logging: Cloud Logging entries:list in time windows. A large install
#   makes many calls (about 297 calls for 50,000 jobs in 14 days), and
#   Cloud Logging allows 60 reads a minute for each project.
# - bigquery: 2 queries (job_timeline, and one for the 6 other fact
#   kinds) on the view events of the insights dataset (insights.tf). BigQuery bills the bytes that
#   the queries read (https://jobvm.dev/docs/optimize "Data source").
#
# auto (default) uses BigQuery when the insights dataset and its daily
# tables exist (insights and insights_tables), and Cloud Logging when they
# do not exist or when a BigQuery query fails. The run state and the
# console show which source a run used.
#
# Permissions for BigQuery: the controller service account gets
# roles/bigquery.jobUser on the project (query jobs) and
# roles/bigquery.dataViewer on the insights dataset and on the linked
# dataset of the insights log bucket (the view events reads it). These
# are read roles. The controller can already read the same lines in Cloud
# Logging (roles/logging.viewer of enable_console).

variable "optimizer_source" {
  description = "The data source of the optimizer rules (https://jobvm.dev/docs/optimize \"Data source\"; needs enable_console). auto: the view events of the insights dataset in BigQuery when insights and insights_tables are true, else Cloud Logging; a failed BigQuery query falls back to Cloud Logging. logging: always Cloud Logging. bigquery: always BigQuery (a run fails when the dataset or its tables do not exist). With auto or bigquery and the dataset, the controller service account gets roles/bigquery.jobUser on the project and roles/bigquery.dataViewer on the insights dataset and on its linked log dataset. A run with BigQuery bills the bytes that its 2 queries read."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "logging", "bigquery"], var.optimizer_source)
    error_message = "optimizer_source must be auto, logging or bigquery."
  }
}

locals {
  # The controller reads the insights dataset for the optimizer.
  optimizer_bigquery = local.console_on && local.insights_tables && var.optimizer_source != "logging"
  # The controller env of this part (vendor_telemetry.tf). The
  # controller also reads JOBVM_INSIGHTS_DATASET and JOBVM_INSIGHTS_TABLES
  # (main.tf).
  optimizer_source_env = {
    JOBVM_OPTIMIZER_SOURCE = var.optimizer_source
  }
}

# roles/bigquery.jobUser on the project: the resource
# controller_insights_job_user (insights_tests.tf) is also for this part.

resource "google_bigquery_dataset_iam_member" "controller_insights_reader" {
  count      = local.optimizer_bigquery || local.insights_findings_on ? 1 : 0
  project    = var.project_id
  dataset_id = google_bigquery_dataset.insights[0].dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_bigquery_dataset_iam_member" "controller_insights_logs_reader" {
  count      = local.optimizer_bigquery || local.insights_findings_on ? 1 : 0
  project    = var.project_id
  dataset_id = google_logging_linked_dataset.insights[0].link_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.controller.email}"
}
