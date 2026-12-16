-- JobVM insights: one row for each
-- "cost: job estimate" line of the controller (https://jobvm.dev/docs/cost-reporting):
-- the list price estimate of one runner VM, create to delete.
-- job_id is the job that the controller launched the VM for. GitHub can
-- give the runner of that VM to another job with the same labels (a
-- runner swap), so job_facts joins a cost line by the VM name, not by
-- job_id. One VM can have two lines when two deletes ran (the cleanup
-- and the janitor); job_facts keeps one line for each created_at.
SELECT
  timestamp,
  DATE(timestamp) AS day,
  SAFE_CAST(JSON_VALUE(json_payload, '$.job') AS INT64) AS job_id,
  TIMESTAMP_SUB(timestamp, INTERVAL CAST(ROUND(IFNULL(LAX_FLOAT64(json_payload.seconds), 0) * 1000) AS INT64) MILLISECOND) AS created_at,
  JSON_VALUE(json_payload, '$.vm') AS vm,
  JSON_VALUE(json_payload, '$.repo') AS repo,
  JSON_VALUE(json_payload, '$.workflow') AS workflow,
  JSON_VALUE(json_payload, '$.machine_type') AS machine_type,
  JSON_VALUE(json_payload, '$.family') AS family,
  JSON_VALUE(json_payload, '$.region') AS region,
  LAX_BOOL(json_payload.spot) AS spot,
  LAX_FLOAT64(json_payload.seconds) AS vm_seconds,
  LAX_FLOAT64(json_payload.usd) AS est_usd,
  LAX_FLOAT64(json_payload.hourly_usd) AS hourly_usd,
  LAX_FLOAT64(json_payload.github_minutes) AS github_minutes,
  LAX_FLOAT64(json_payload.github_usd) AS github_usd,
  -- The new columns go to the end. on_demand_usd: the estimate of the
  -- same VM life at the on-demand price (also for a spot VM). A line of
  -- an older controller has no field: an on-demand VM then uses usd, a
  -- spot VM gives NULL.
  COALESCE(NULLIF(LAX_FLOAT64(json_payload.on_demand_usd), 0),
    IF(LAX_BOOL(json_payload.spot) = FALSE, LAX_FLOAT64(json_payload.usd), NULL)) AS on_demand_usd,
  -- workflow is the GCE label value of the workflow name (lowercase,
  -- [a-z0-9_-], 63 characters at most). workflow_name is the name as
  -- GitHub gives it (NULL in a line of an older controller). workflow_key
  -- is the label form: the same value as workflow_key of events and
  -- job_facts, so a join by workflow uses it.
  JSON_VALUE(json_payload, '$.workflow_name') AS workflow_name,
  SUBSTR(REGEXP_REPLACE(LOWER(JSON_VALUE(json_payload, '$.workflow')), r'[^a-z0-9_-]', '_'), 1, 63) AS workflow_key
FROM `${logs}`
WHERE JSON_VALUE(json_payload, '$.message') = 'cost: job estimate'
