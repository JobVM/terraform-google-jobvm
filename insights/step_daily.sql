-- JobVM insights: one row for each
-- UTC day, repository, workflow, job name and step. A step regression
-- shows as a rise of wall_ms_p50 from one day to the next.
SELECT
  day,
  repo,
  workflow,
  job_name,
  step,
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
  SUM(rx_bytes) AS rx_bytes
FROM `${dataset}.step_facts`
GROUP BY day, repo, workflow, job_name, step
