-- JobVM insights: one row for each
-- attempt of a workflow run. The run record is the newest run.state line
-- of the attempt (the workflow_run webhook; the App needs the event,
-- https://jobvm.dev/docs/github-apps). The job columns sum the JobVM jobs of the attempt
-- (job_facts). A run with no JobVM job has run columns only. A run of an
-- App without the event has job columns only.
--
-- superseded: the run was cancelled, and a newer run of the same
-- repository, workflow file and branch started before the cancel or in
-- the 60 s after it (a newer push cancelled it, for example with a
-- concurrency group). The job minutes and the cost of a superseded run
-- are the waste of the cancel.
WITH
s AS (
  SELECT
    run_id,
    LAX_INT64(details.run_attempt) AS run_attempt,
    ARRAY_AGG(STRUCT(timestamp, reason, repo, workflow, duration_ms, details)
      ORDER BY IF(reason = 'completed', 1, 0) DESC, timestamp DESC LIMIT 1)[OFFSET(0)] AS r
  FROM `${dataset}.events`
  WHERE event = 'run.state' AND run_id IS NOT NULL
  GROUP BY 1, 2
),
sr AS (
  SELECT
    run_id,
    run_attempt,
    r.timestamp,
    r.reason AS state,
    r.repo,
    r.workflow AS run_name,
    r.duration_ms AS run_ms,
    LAX_INT64(r.details.workflow_id) AS workflow_id,
    JSON_VALUE(r.details, '$.workflow_path') AS workflow_path,
    LAX_INT64(r.details.run_number) AS run_number,
    JSON_VALUE(r.details, '$.event') AS trigger,
    JSON_VALUE(r.details, '$.status') AS status,
    JSON_VALUE(r.details, '$.conclusion') AS conclusion,
    JSON_VALUE(r.details, '$.head_sha') AS head_sha,
    JSON_VALUE(r.details, '$.head_branch') AS head_branch,
    JSON_VALUE(r.details, '$.pull_requests') AS pull_requests,
    JSON_VALUE(r.details, '$.actor') AS actor,
    JSON_VALUE(r.details, '$.triggering_actor') AS triggering_actor,
    LAX_BOOL(r.details.fork) AS fork,
    SAFE_CAST(JSON_VALUE(r.details, '$.created_at') AS TIMESTAMP) AS created_at,
    SAFE_CAST(JSON_VALUE(r.details, '$.run_started_at') AS TIMESTAMP) AS run_started_at,
    SAFE_CAST(JSON_VALUE(r.details, '$.updated_at') AS TIMESTAMP) AS updated_at
  FROM s
),
-- The next run of the same repository, workflow and branch.
nx AS (
  SELECT sr.*,
    LEAD(created_at) OVER (PARTITION BY repo, workflow_id, head_branch ORDER BY created_at, run_id, run_attempt) AS next_created_at
  FROM sr
),
j AS (
  SELECT
    run_id,
    run_attempt,
    MIN(day) AS day,
    ANY_VALUE(repo) AS repo,
    ANY_VALUE(workflow) AS workflow,
    ANY_VALUE(head_sha) AS head_sha,
    ANY_VALUE(head_branch) AS head_branch,
    COUNT(*) AS jobs,
    COUNTIF(conclusion = 'success') AS successes,
    COUNTIF(conclusion IN ('failure', 'timed_out', 'startup_failure')) AS failures,
    COUNTIF(conclusion = 'cancelled') AS cancelled_jobs,
    COUNTIF(infra_failure) AS infra_failures,
    MIN(queued_at) AS first_queued_at,
    MAX(ended_at) AS last_ended_at,
    SUM(job_ms) / 60000 AS job_minutes,
    SUM(queue_to_start_ms) / 60000 AS queue_minutes,
    MAX(queue_to_start_ms) AS max_queue_ms,
    SUM(est_usd) AS est_usd,
    SUM(github_usd) AS github_usd,
    SUM(unused_vm_usd) AS unused_vm_usd
  FROM `${dataset}.job_facts`
  WHERE run_id IS NOT NULL AND run_attempt IS NOT NULL
  GROUP BY 1, 2
)
SELECT
  COALESCE(j.day, DATE(nx.timestamp)) AS day,
  run_id,
  run_attempt,
  COALESCE(nx.repo, j.repo) AS repo,
  -- The workflow name of the jobs; the run name (run-name) when the run
  -- had no JobVM job.
  COALESCE(j.workflow, nx.run_name) AS workflow,
  nx.run_name,
  nx.workflow_id,
  nx.workflow_path,
  nx.run_number,
  nx.trigger,
  nx.state,
  nx.status,
  nx.conclusion,
  COALESCE(nx.head_sha, j.head_sha) AS head_sha,
  COALESCE(nx.head_branch, j.head_branch) AS head_branch,
  nx.pull_requests,
  nx.actor,
  nx.triggering_actor,
  nx.fork,
  nx.created_at,
  nx.run_started_at,
  nx.updated_at,
  nx.run_ms,
  nx.conclusion = 'cancelled' AND nx.next_created_at IS NOT NULL
    AND nx.next_created_at <= TIMESTAMP_ADD(nx.updated_at, INTERVAL 60 SECOND) AS superseded,
  IFNULL(j.jobs, 0) AS jobs,
  IFNULL(j.successes, 0) AS successes,
  IFNULL(j.failures, 0) AS failures,
  IFNULL(j.cancelled_jobs, 0) AS cancelled_jobs,
  IFNULL(j.infra_failures, 0) AS infra_failures,
  j.first_queued_at,
  j.last_ended_at,
  -- From the first queued JobVM job to the end of the last one; the run
  -- time of GitHub (run_ms) also has the jobs on other runners.
  TIMESTAMP_DIFF(j.last_ended_at, j.first_queued_at, MILLISECOND) AS jobvm_span_ms,
  j.job_minutes,
  j.queue_minutes,
  j.max_queue_ms,
  j.est_usd,
  j.github_usd,
  j.unused_vm_usd
FROM nx
FULL OUTER JOIN j USING (run_id, run_attempt)
