-- JobVM insights (opt-in insights_tests): the time trend of each test: one row for each day,
-- job key and test, from test_facts. Skipped tests do not count. Compare
-- p50_ms of a test across days to find a test that became slow.
SELECT
  day,
  repo,
  workflow,
  job_name,
  suite,
  test_name,
  COUNT(*) AS runs,
  COUNTIF(result IN ('failed', 'error')) AS failures,
  COUNTIF(retried_in_job OR passed_on_rerun) AS flaky_results,
  APPROX_QUANTILES(time_ms, 100)[OFFSET(50)] AS p50_ms,
  APPROX_QUANTILES(time_ms, 100)[OFFSET(95)] AS p95_ms,
  SUM(time_ms) / 60000 AS total_min
FROM `${dataset}.test_facts`
WHERE result != 'skipped'
GROUP BY 1, 2, 3, 4, 5, 6
