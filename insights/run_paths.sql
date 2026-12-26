-- JobVM insights: one row for each
-- attempt of a completed push or pull_request run with the changed paths
-- of its commit range (the event run.paths: one GitHub compare call), and
-- the JobVM jobs of the attempt (run_facts). The paths are prefixes only:
-- the first two folders of each changed file ("(root)" for a file at the
-- top), with the count of files. No full path is in the data.
--
-- state: ok, no_data (skip: trigger, no_base, same_commit), denied (the
-- App has no Contents: read; why), rate_limited or error.
-- docs_only: all changed files are documentation (docs/, *.md, ...): the
-- rule path_filter of the optimizer reads the same data.
WITH
p AS (
  SELECT
    run_id,
    LAX_INT64(details.run_attempt) AS run_attempt,
    ARRAY_AGG(STRUCT(timestamp, reason, repo, workflow, details) ORDER BY timestamp DESC LIMIT 1)[OFFSET(0)] AS r
  FROM `${dataset}.events`
  WHERE event = 'run.paths' AND run_id IS NOT NULL
  GROUP BY 1, 2
),
k AS (
  SELECT
    p.*,
    LAX_INT64(r.details.files) AS files,
    IFNULL(LAX_INT64(r.details.kinds.docs), 0) AS docs_files,
    IFNULL(LAX_INT64(r.details.kinds.code), 0) AS code_files,
    IFNULL(LAX_INT64(r.details.kinds.test), 0) AS test_files,
    IFNULL(LAX_INT64(r.details.kinds.deps), 0) AS deps_files,
    IFNULL(LAX_INT64(r.details.kinds.workflow), 0) AS workflow_files,
    IFNULL(LAX_INT64(r.details.kinds.docker), 0) AS docker_files,
    IFNULL(LAX_INT64(r.details.kinds.config), 0) AS config_files,
    IFNULL(LAX_INT64(r.details.kinds.other), 0) AS other_files
  FROM p
)
SELECT
  COALESCE(rf.day, DATE(k.r.timestamp)) AS day,
  k.run_id,
  k.run_attempt,
  k.r.repo AS repo,
  COALESCE(rf.workflow, k.r.workflow) AS workflow,
  k.r.reason AS state,
  JSON_VALUE(k.r.details, '$.trigger') AS trigger,
  JSON_VALUE(k.r.details, '$.range') AS range_kind,
  JSON_VALUE(k.r.details, '$.base') AS base,
  JSON_VALUE(k.r.details, '$.head') AS head,
  LAX_BOOL(k.r.details.cached) AS cached,
  COALESCE(JSON_VALUE(k.r.details, '$.skip'), JSON_VALUE(k.r.details, '$.why'), JSON_VALUE(k.r.details, '$.error')) AS note,
  k.files,
  LAX_BOOL(k.r.details.files_truncated) AS files_truncated,
  LAX_INT64(k.r.details.commits) AS commits,
  LAX_INT64(k.r.details.additions) AS additions,
  LAX_INT64(k.r.details.deletions) AS deletions,
  k.docs_files,
  k.code_files,
  k.test_files,
  k.deps_files,
  k.workflow_files,
  k.docker_files,
  k.config_files,
  k.other_files,
  k.files > 0 AND k.docs_files = k.files AS docs_only,
  ARRAY(
    SELECT AS STRUCT JSON_VALUE(x, '$.path') AS path, LAX_INT64(x.files) AS files
    FROM UNNEST(JSON_QUERY_ARRAY(k.r.details, '$.prefixes')) AS x
  ) AS prefixes,
  -- Since 1.2.1 the event has a list (ext_counts), before an object (exts).
  ARRAY(
    SELECT AS STRUCT JSON_VALUE(x, '$.ext') AS ext, LAX_INT64(x.files) AS files
    FROM UNNEST(JSON_QUERY_ARRAY(k.r.details, '$.ext_counts')) AS x
    UNION ALL
    -- JSON_KEYS gives a name with a dot as a JSON string, with the quote
    -- characters. The subscript needs the plain name.
    SELECT AS STRUCT o.ext, LAX_INT64(k.r.details.exts[o.ext]) AS files
    FROM (
      SELECT IF(STARTS_WITH(e, '"'), JSON_VALUE(SAFE.PARSE_JSON(e)), e) AS ext
      FROM UNNEST(JSON_KEYS(k.r.details.exts, 1)) AS e
    ) AS o
  ) AS exts,
  rf.trigger AS run_trigger,
  rf.conclusion,
  rf.head_branch,
  rf.jobs,
  rf.failures,
  rf.job_minutes,
  rf.queue_minutes,
  rf.est_usd
FROM k
LEFT JOIN `${dataset}.run_facts` rf USING (run_id, run_attempt)
