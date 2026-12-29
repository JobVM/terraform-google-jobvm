-- JobVM insights: one row for each
-- attempt of a job that did not pass and that a later attempt of the same
-- run ran again (a re-run gives the job a new job ID, and the same run_id
-- with a higher run_attempt). A job is the same job by its repository,
-- workflow and job name in the run.
--
-- flaky: the attempt failed for a reason of the job (conclusion failure
-- or timed_out, not an infrastructure failure class), and the next
-- attempt passed. rerun_wait_ms: from the end of this attempt to the end
-- of the next attempt (the extra wait of the developer). The optimizer
-- rule flaky (https://jobvm.dev/docs/optimize) uses the same definition.
WITH a AS (
  SELECT day, ended_at, job_id, run_id, run_attempt, repo, workflow, job_name, head_sha, head_branch,
    conclusion, failure_class, infra_failure, failed_step, failure_sig, error_sig, error_shape, machine_type, spot, job_ms, est_usd
  FROM `${dataset}.job_facts`
  WHERE run_id IS NOT NULL AND run_attempt IS NOT NULL
),
n AS (
  SELECT a.*,
    LEAD(STRUCT(job_id, run_attempt, ended_at, conclusion, job_ms, est_usd))
      OVER (PARTITION BY run_id, repo, workflow, job_name ORDER BY run_attempt, ended_at) AS nx
  FROM a
)
SELECT
  day,
  ended_at,
  job_id,
  run_id,
  run_attempt,
  repo,
  workflow,
  job_name,
  head_sha,
  head_branch,
  conclusion,
  failure_class,
  infra_failure,
  failed_step,
  failure_sig,
  error_sig,
  error_shape,
  machine_type,
  spot,
  job_ms,
  est_usd,
  nx.job_id AS rerun_job_id,
  nx.run_attempt AS rerun_attempt,
  nx.conclusion AS rerun_conclusion,
  nx.job_ms AS rerun_job_ms,
  nx.est_usd AS rerun_est_usd,
  TIMESTAMP_DIFF(nx.ended_at, ended_at, MILLISECOND) AS rerun_wait_ms,
  conclusion IN ('failure', 'timed_out') AND IFNULL(failure_class, 'job') = 'job' AND nx.conclusion = 'success' AS flaky
FROM n
WHERE nx.job_id IS NOT NULL
  AND IFNULL(conclusion, '') != 'success'
