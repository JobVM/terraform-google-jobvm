-- JobVM insights: one row for each
-- decision event line of the install (https://jobvm.dev/docs/events).
-- ${logs} is the _AllLogs view of the linked dataset of the insights log
-- bucket. Terraform makes this view from this file (terraform/insights.tf).
SELECT
  timestamp,
  DATE(timestamp) AS day,
  JSON_VALUE(json_payload, '$.event') AS event,
  JSON_VALUE(json_payload, '$.reason') AS reason,
  SAFE_CAST(JSON_VALUE(json_payload, '$.job_id') AS INT64) AS job_id,
  SAFE_CAST(JSON_VALUE(json_payload, '$.run_id') AS INT64) AS run_id,
  JSON_VALUE(json_payload, '$.repo') AS repo,
  JSON_VALUE(json_payload, '$.workflow') AS workflow,
  JSON_VALUE(json_payload, '$.job_name') AS job_name,
  JSON_VALUE(json_payload, '$.runner') AS runner,
  JSON_VALUE(json_payload, '$.vm') AS vm,
  JSON_VALUE(json_payload, '$.zone') AS zone,
  JSON_VALUE(json_payload, '$.machine_type') AS machine_type,
  LAX_BOOL(json_payload.spot) AS spot,
  JSON_VALUE(json_payload, '$.runtime') AS runtime,
  LAX_INT64(json_payload.attempt) AS attempt,
  LAX_INT64(json_payload.duration_ms) AS duration_ms,
  JSON_VALUE(json_payload, '$.trace_id') AS trace_id,
  json_payload.details AS details,
  -- workflow is the name as GitHub gives it for most events, and the GCE
  -- label value for the VM events (vm.*). workflow_key is the label form
  -- of both (lowercase, [a-z0-9_-], 63 characters at most): the join key
  -- with cost_lines.
  SUBSTR(REGEXP_REPLACE(LOWER(JSON_VALUE(json_payload, '$.workflow')), r'[^a-z0-9_-]', '_'), 1, 63) AS workflow_key
FROM `${logs}`
WHERE LAX_INT64(json_payload.jobvm_event) >= 1
  AND JSON_VALUE(json_payload, '$.install') = '${install}'
