-- JobVM: the billing export rows of one project (https://jobvm.dev/docs/cost-reporting).
-- Terraform makes a BigQuery view from this file (terraform/cost_view.tf)
-- when billing_export_access = "authorized_view". The view is an
-- authorized view on the export dataset. Its readers see only the rows of
-- the install project.
-- The template variable "table" is the Cloud Billing detailed export
-- table. The template variable "partition" gives the column
-- export_partition: the ingestion partition of a table, or the day of
-- export_time for a view. See cost_view.tf.
SELECT
  *,
  ${partition} AS export_partition
FROM `${table}`
WHERE project.id = '${project}'
