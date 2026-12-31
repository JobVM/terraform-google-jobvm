-- JobVM insights: one row for each
-- UTC day, repository, workflow and job name. The re-run columns come
-- from rerun_facts: the attempts that a later attempt re-ran, by the
-- day of the attempt that did not pass.
WITH r AS (
  SELECT day, repo, workflow, job_name,
    COUNT(*) AS rerun_attempts,
    COUNTIF(flaky) AS flaky_attempts,
    SUM(IF(flaky, rerun_wait_ms, 0)) / 60000 AS flaky_wait_minutes,
    SUM(IF(flaky, est_usd, 0)) AS flaky_est_usd
  FROM `${dataset}.rerun_facts`
  GROUP BY day, repo, workflow, job_name
),
d AS (
SELECT
  day,
  repo,
  workflow,
  job_name,
  COUNT(*) AS jobs,
  COUNTIF(conclusion = 'success') AS successes,
  COUNTIF(conclusion IN ('failure', 'timed_out', 'startup_failure')) AS failures,
  COUNTIF(conclusion = 'cancelled') AS cancelled,
  COUNTIF(infra_failure) AS infra_failures,
  COUNTIF(timeline = 'no_runner') AS no_runner,
  COUNTIF(run_attempt > 1) AS rerun_jobs,
  COUNTIF(preemptions > 0) AS preempted_jobs,
  -- Not a kill at a memory limit inside the job: a larger VM does not help.
  COUNTIF(oom_kills > 0 AND IFNULL(oom_cause, '') != 'limit') AS oom_jobs,
  SUM(job_ms) / 60000 AS job_minutes,
  APPROX_QUANTILES(job_ms, 100)[SAFE_OFFSET(50)] AS job_ms_p50,
  APPROX_QUANTILES(job_ms, 100)[SAFE_OFFSET(95)] AS job_ms_p95,
  APPROX_QUANTILES(queue_to_start_ms, 100)[SAFE_OFFSET(50)] AS queue_to_start_ms_p50,
  APPROX_QUANTILES(queue_to_start_ms, 100)[SAFE_OFFSET(95)] AS queue_to_start_ms_p95,
  AVG(cpu_p95_pm) / 10 AS cpu_p95_pct_avg,
  AVG(SAFE_DIVIDE(mem_p95_mb, mem_total_mb)) * 100 AS mem_p95_pct_avg,
  AVG(psi_mem_full_p95) AS psi_mem_full_p95_avg,
  AVG(psi_io_full_p95) AS psi_io_full_p95_avg,
  SUM(est_usd) AS est_usd,
  SUM(real_cost_usd) AS real_cost_usd,
  SUM(github_usd) AS github_usd,
  SUM(IF(conclusion IN ('failure', 'timed_out', 'startup_failure'), est_usd, 0)) AS failed_est_usd,
  SUM(IF(conclusion = 'cancelled', est_usd, 0)) AS cancelled_est_usd,
  -- VMs that ran no job (a hedge VM that lost, a VM whose job another
  -- runner took), by the job that they were launched for.
  SUM(unused_vm_usd) AS unused_vm_usd,
  SUM(IF(preemptions > 0, est_usd, 0)) AS preempted_est_usd,
  SUM(cache_hits) AS cache_hits,
  SUM(cache_misses) AS cache_misses,
  SUM(cache_restore_ms) / 1000 AS cache_restore_s,
  SUM(cache_upload_ms) / 1000 AS cache_upload_s,
  -- The jobs and the cost by the kind of the sender.
  COUNTIF(actor_kind = 'person') AS person_jobs,
  COUNTIF(actor_kind = 'bot') AS bot_jobs,
  COUNTIF(actor_kind = 'coding_agent') AS coding_agent_jobs,
  SUM(IF(actor_kind = 'person', est_usd, 0)) AS person_est_usd,
  SUM(IF(actor_kind = 'bot', est_usd, 0)) AS bot_est_usd,
  SUM(IF(actor_kind = 'coding_agent', est_usd, 0)) AS coding_agent_est_usd,
  SUM(IF(actor_kind = 'coding_agent', job_ms, 0)) / 60000 AS coding_agent_minutes,
  -- The carbon estimate (https://jobvm.dev/docs/optimize "Carbon estimate"): the
  -- sum of the estimated energy (Wh) and the location-based CO2e (g) of
  -- the jobs with an estimate. An estimate, not a measurement.
  SUM(energy_wh) AS energy_wh,
  SUM(co2e_g) AS co2e_g
FROM `${dataset}.job_facts`
GROUP BY day, repo, workflow, job_name
)
SELECT
  d.*,
  IFNULL(r.rerun_attempts, 0) AS rerun_attempts,
  IFNULL(r.flaky_attempts, 0) AS flaky_attempts,
  IFNULL(r.flaky_wait_minutes, 0) AS flaky_wait_minutes,
  IFNULL(r.flaky_est_usd, 0) AS flaky_est_usd
FROM d
LEFT JOIN r USING (day, repo, workflow, job_name)
