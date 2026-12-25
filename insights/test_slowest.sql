-- JobVM insights (opt-in insights_tests): the time of each test of each job key in the last 30
-- days, from test_facts. Skipped tests do not count. The counts are for
-- the jobs where the test was one of the 50 slowest or failed: a fast
-- passed test has no row. Sort by p95_ms or total_min.
SELECT
  repo,
  workflow,
  job_name,
  suite,
  test_name,
  COUNT(*) AS runs,
  COUNTIF(result IN ('failed', 'error')) AS failures,
  APPROX_QUANTILES(time_ms, 100)[OFFSET(50)] AS p50_ms,
  APPROX_QUANTILES(time_ms, 100)[OFFSET(95)] AS p95_ms,
  MAX(time_ms) AS max_ms,
  SUM(time_ms) / 60000 AS total_min,
  MIN(day) AS first_day,
  MAX(day) AS last_day
FROM `${dataset}.test_facts`
WHERE day >= DATE_SUB(CURRENT_DATE(), INTERVAL 30 DAY)
  AND result != 'skipped'
GROUP BY 1, 2, 3, 4, 5
