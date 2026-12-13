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

variable "billing_export_table" {
  description = "Optional table ID of the Cloud Billing detailed export in billing_export_dataset, for example gcp_billing_export_resource_v1_XXXXXX_XXXXXX_XXXXXX. With it, Terraform makes the view NAME_job_cost (real cost per job) in the same dataset. jobvm doctor (gcp.billing-export) prints the table ID."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^([A-Za-z0-9_]+)?$", var.billing_export_table)) && length(var.billing_export_table) <= 1024
    error_message = "billing_export_table must be a BigQuery table ID: letters, digits and underscores."
  }
}

locals {
  job_cost_view_on = var.billing_export_dataset != "" && var.billing_export_table != ""
  # The view ID: the install name with "-" as "_" (one view for each install).
  job_cost_view_id = "${replace(var.name, "-", "_")}_job_cost"
  job_cost_view    = local.job_cost_view_on ? "${var.project_id}.${var.billing_export_dataset}.${local.job_cost_view_id}" : ""
}

resource "google_bigquery_table" "job_cost" {
  count               = local.job_cost_view_on ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.billing[0].dataset_id
  table_id            = local.job_cost_view_id
  description         = "JobVM: real cost per job, repository and workflow from the billing export (https://jobvm.dev/docs/cost-reporting)"
  deletion_protection = false
  view {
    query          = templatefile("${path.module}/job_cost_view.sql", { table = "${var.project_id}.${var.billing_export_dataset}.${var.billing_export_table}" })
    use_legacy_sql = false
  }
}

output "billing_job_cost_view" {
  description = "The BigQuery view of the real cost per job (project.dataset.view), or null. jobvm cost --real reads it."
  value       = local.job_cost_view_on ? local.job_cost_view : null
}
