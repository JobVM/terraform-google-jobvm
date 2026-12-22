-- JobVM insights: one row for each
-- UTC day, repository, workflow, job name and step. A step regression
-- shows as a rise of wall_ms_p50 from one day to the next.
--
-- The key of a step is step_key of step_facts: the GitHub step name when
-- the join applies, else the eBPF step ID. A new step thus does not move
-- the rows of the later steps. step is the most common eBPF step ID of
-- the key on the day; step_name is the GitHub step name (NULL: no join).
WITH s AS (
  SELECT *, IFNULL(step_key, step) AS k
  FROM `${dataset}.step_facts`
)
SELECT
  day,
  repo,
  workflow,
  job_name,
  APPROX_TOP_COUNT(step, 1)[SAFE_OFFSET(0)].value AS step,
  ANY_VALUE(exe) AS exe,
  COUNT(*) AS runs,
  COUNTIF(exit_code != 0) AS failed_runs,
  APPROX_QUANTILES(wall_ms, 100)[SAFE_OFFSET(50)] AS wall_ms_p50,
  APPROX_QUANTILES(wall_ms, 100)[SAFE_OFFSET(95)] AS wall_ms_p95,
  SUM(wall_ms) / 60000 AS wall_minutes,
  AVG(cpu_share) AS cpu_share_avg,
  AVG(psi_cpu_some_p95) AS psi_cpu_some_p95_avg,
  AVG(psi_mem_full_p95) AS psi_mem_full_p95_avg,
  AVG(psi_io_full_p95) AS psi_io_full_p95_avg,
  SUM(dns_failures) AS dns_failures,
  SUM(tcp_failures) AS tcp_failures,
  SUM(rx_bytes) AS rx_bytes,
  -- The new columns go to the end.
  k AS step_key,
  ANY_VALUE(gh_step_name) AS step_name
FROM s
GROUP BY day, repo, workflow, job_name, k
