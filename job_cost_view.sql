-- JobVM: the real cost of each job (https://jobvm.dev/docs/cost-reporting).
-- Terraform makes a BigQuery view from this file (terraform/cost_view.tf).
-- The template variable "table" is the Cloud Billing detailed export
-- table, a view of it, or the view NAME_billing_export_rows. The
-- template variable "partition" gives the column export_partition: the
-- ingestion partition of the export table, the day of export_time for a
-- view (a view has no pseudo-columns), or the column export_partition of
-- NAME_billing_export_rows. See cost_view.tf.
-- One row for each export row of a JobVM VM or disk. "jobvm cost --real"
-- and the doctor check gcp.cost-accuracy read these columns.
SELECT
  ${partition} AS export_partition,
  DATE(usage_start_time) AS day,
  IFNULL((SELECT value FROM UNNEST(labels) WHERE key = 'jobvm-install'), '') AS install,
  IFNULL((SELECT value FROM UNNEST(labels) WHERE key = 'jobvm-job'), '') AS job_id,
  CONCAT(
    IFNULL((SELECT value FROM UNNEST(labels) WHERE key = 'jobvm-owner'), ''), '/',
    IFNULL((SELECT value FROM UNNEST(labels) WHERE key = 'jobvm-repo'), '')) AS repo,
  IFNULL((SELECT value FROM UNNEST(labels) WHERE key = 'jobvm-workflow'), '') AS workflow,
  IFNULL((SELECT value FROM UNNEST(labels) WHERE key = 'jobvm'), '') AS kind,
  resource.name AS resource,
  service.description AS service,
  sku.description AS sku,
  usage_start_time AS usage_start,
  usage_end_time AS usage_end,
  cost,
  IFNULL((SELECT SUM(c.amount) FROM UNNEST(credits) c), 0) AS credits,
  cost + IFNULL((SELECT SUM(c.amount) FROM UNNEST(credits) c), 0) AS net_cost,
  currency,
  (cost + IFNULL((SELECT SUM(c.amount) FROM UNNEST(credits) c), 0)) / IF(IFNULL(currency_conversion_rate, 0) = 0, 1, currency_conversion_rate) AS net_cost_usd,
  export_time,
  -- The cost before the credits, in USD. A free trial credit makes the
  -- net cost 0; the insights view job_facts reads this column too.
  cost / IF(IFNULL(currency_conversion_rate, 0) = 0, 1, currency_conversion_rate) AS gross_cost_usd
FROM `${table}`
WHERE EXISTS (SELECT 1 FROM UNNEST(labels) WHERE key = 'jobvm' AND value IN ('runner', 'pool', 'sticky'))
