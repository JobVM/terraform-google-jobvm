# --- Real cost per job (BigQuery view) ---------------------------------------
#
# A view of the Cloud Billing detailed export with the cost of each job,
# repository and workflow (https://jobvm.dev/docs/cost-reporting). The VMs and their disks
# have the labels jobvm-job, jobvm-owner, jobvm-repo and jobvm-workflow;
# the export copies them to each row. "jobvm cost --real" and the doctor
# check gcp.cost-accuracy read the view.
#
# The export table name is known only after a billing account admin turns
# the export on (Billing > Billing export > Detailed usage cost). Set
# billing_export_table then. The doctor check gcp.billing-export prints
# the name.
#
# One billing account has one export dataset. It is often in a shared
# admin project, not in the install project. For that case, set
# billing_export_table to the full name PROJECT.DATASET.TABLE. The view
# NAME_job_cost stays in billing_export_dataset of the install project.
# BigQuery reads a view across projects only in one location: the
# location of billing_export_dataset (billing_export_location) must be
# the location of the export dataset.
#
# Access to an export dataset in another project (billing_export_access):
# - direct: the view reads the export table. Each reader of the view
#   needs read access to the export dataset too.
# - authorized_view: Terraform makes the view NAME_billing_export_rows in
#   billing_export_dataset. It has only the rows of the install project.
#   Terraform adds it as an authorized view to the export dataset. The
#   readers then need read access to billing_export_dataset only. The
#   Terraform identity needs bigquery.datasets.update on the export
#   dataset.
#
# The export_partition column: the detailed export table is partitioned
# by ingestion time (the pseudo-column _PARTITIONTIME). A filter on it
# limits the bytes that a query reads. A view has no pseudo-columns, so
# a view as the source uses the day of export_time. In a test export,
# the two days were the same for all rows (docs/research).

variable "billing_export_table" {
  description = "Optional Cloud Billing detailed export table. A table ID in billing_export_dataset, for example gcp_billing_export_resource_v1_XXXXXX_XXXXXX_XXXXXX, or a full name PROJECT.DATASET.TABLE for an export dataset in another project (often a shared admin project). The source can also be a view. With it, Terraform makes the view NAME_job_cost (real cost per job) in billing_export_dataset. jobvm doctor (gcp.billing-export) prints the table ID. See billing_export_access for another project."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^((([a-z0-9.-]+:)?[a-z][a-z0-9-]{4,28}[a-z0-9])\\.[A-Za-z0-9_]+\\.[A-Za-z0-9_]+|[A-Za-z0-9_]*)$", var.billing_export_table)) && length(var.billing_export_table) <= 1024
    error_message = "billing_export_table must be a BigQuery table ID (letters, digits and underscores) or a full name PROJECT.DATASET.TABLE."
  }
}

variable "billing_export_access" {
  description = "How the view NAME_job_cost reads a billing_export_table in another dataset (PROJECT.DATASET.TABLE). direct (default): the view reads the export table, and each reader of the view (the controller service account for insights findings, the user of jobvm cost --real) needs roles/bigquery.dataViewer on the export dataset. authorized_view: Terraform makes the view NAME_billing_export_rows (only the rows of the install project) in billing_export_dataset and adds it to the export dataset as an authorized view. The Terraform identity then needs bigquery.datasets.update on the export dataset."
  type        = string
  default     = "direct"
  validation {
    condition     = contains(["direct", "authorized_view"], var.billing_export_access)
    error_message = "billing_export_access must be direct or authorized_view."
  }
}

variable "billing_export_partition" {
  description = "The source of the column export_partition of the view NAME_job_cost. auto (default): _PARTITIONTIME when the table ID of billing_export_table starts with gcp_billing_export_ (the export table: a filter reads only the partitions of the period), else the day of export_time (a view has no _PARTITIONTIME). ingestion_time: always _PARTITIONTIME. export_time: always TIMESTAMP_TRUNC(export_time, DAY); a query of a table then reads all partitions."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "ingestion_time", "export_time"], var.billing_export_partition)
    error_message = "billing_export_partition must be auto, ingestion_time or export_time."
  }
}

locals {
  job_cost_view_on = var.billing_export_dataset != "" && var.billing_export_table != ""
  # The view ID: the install name with "-" as "_" (one view for each install).
  job_cost_view_id = "${replace(var.name, "-", "_")}_job_cost"
  job_cost_view    = local.job_cost_view_on ? "${var.project_id}.${var.billing_export_dataset}.${local.job_cost_view_id}" : ""

  # The parts of billing_export_table: [project, dataset, table]. A short
  # table ID is in billing_export_dataset of the install project.
  billing_export_parts   = local.job_cost_view_on ? regex("^(?:(.+)\\.([A-Za-z0-9_]+)\\.)?([A-Za-z0-9_]+)$", var.billing_export_table) : [null, null, ""]
  billing_export_project = coalesce(local.billing_export_parts[0], var.project_id)
  billing_export_ds      = coalesce(local.billing_export_parts[1], var.billing_export_dataset, "-")
  billing_export_source  = local.job_cost_view_on ? "${local.billing_export_project}.${local.billing_export_ds}.${local.billing_export_parts[2]}" : ""
  # true when the export table is not in billing_export_dataset.
  billing_export_external = local.job_cost_view_on && (local.billing_export_project != var.project_id || local.billing_export_ds != var.billing_export_dataset)
  billing_export_rows_on  = local.billing_export_external && var.billing_export_access == "authorized_view"
  billing_export_rows_id  = "${replace(var.name, "-", "_")}_billing_export_rows"
  # The expression of export_partition on the export source.
  billing_export_partition_expr = (
    var.billing_export_partition == "ingestion_time" ||
    (var.billing_export_partition == "auto" && startswith(local.billing_export_parts[2], "gcp_billing_export_"))
  ) ? "_PARTITIONTIME" : "TIMESTAMP_TRUNC(export_time, DAY)"
}

# The authorized view: only the export rows of the install project.
resource "google_bigquery_table" "billing_export_rows" {
  count               = local.billing_export_rows_on ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.billing[0].dataset_id
  table_id            = local.billing_export_rows_id
  description         = "JobVM: the billing export rows of project ${var.project_id}; an authorized view on ${local.billing_export_project}.${local.billing_export_ds} (https://jobvm.dev/docs/cost-reporting)"
  deletion_protection = false
  view {
    query = templatefile("${path.module}/billing_export_rows.sql", {
      table     = local.billing_export_source
      project   = var.project_id
      partition = local.billing_export_partition_expr
    })
    use_legacy_sql = false
  }
}

# Adds the view to the access list of the export dataset. It needs
# bigquery.datasets.update on that dataset.
resource "google_bigquery_dataset_access" "billing_export_rows" {
  count      = local.billing_export_rows_on ? 1 : 0
  project    = local.billing_export_project
  dataset_id = local.billing_export_ds
  view {
    project_id = var.project_id
    dataset_id = google_bigquery_dataset.billing[0].dataset_id
    table_id   = google_bigquery_table.billing_export_rows[0].table_id
  }
}

resource "google_bigquery_table" "job_cost" {
  count               = local.job_cost_view_on ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.billing[0].dataset_id
  table_id            = local.job_cost_view_id
  description         = "JobVM: real cost per job, repository and workflow from the billing export (https://jobvm.dev/docs/cost-reporting)"
  deletion_protection = false
  view {
    query = templatefile("${path.module}/job_cost_view.sql", {
      table     = local.billing_export_rows_on ? "${var.project_id}.${var.billing_export_dataset}.${local.billing_export_rows_id}" : local.billing_export_source
      partition = local.billing_export_rows_on ? "export_partition" : local.billing_export_partition_expr
    })
    use_legacy_sql = false
  }
  lifecycle {
    precondition {
      condition     = var.billing_export_access == "direct" || local.billing_export_external
      error_message = "billing_export_access = \"authorized_view\" needs a billing_export_table in another dataset: PROJECT.DATASET.TABLE."
    }
  }
  depends_on = [google_bigquery_dataset_access.billing_export_rows]
}

output "billing_job_cost_view" {
  description = "The BigQuery view of the real cost per job (project.dataset.view), or null. jobvm cost --real reads it."
  value       = local.job_cost_view_on ? local.job_cost_view : null
}

output "billing_export_source" {
  description = "The full name of the billing export table that the view of the real cost per job reads (PROJECT.DATASET.TABLE), or null."
  value       = local.job_cost_view_on ? local.billing_export_source : null
}
