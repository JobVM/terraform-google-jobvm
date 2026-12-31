-- JobVM insights (opt-in insights_tests): the tests of the last 30 days that failed and then
-- passed: on a retry in the same job (retried_in_job), or when a later
-- attempt of the same run passed (passed_on_rerun). One row for each test
-- of each job key with at least one flaky result. Sort by flaky_results.
SELECT
  repo,
  workflow,
  job_name,
  suite,
  test_name,
  COUNTIF(retried_in_job OR passed_on_rerun) AS flaky_results,
  COUNTIF(retried_in_job) AS retried_in_job,
  COUNTIF(passed_on_rerun) AS passed_on_rerun,
  COUNTIF(result IN ('failed', 'error')) AS failures,
  COUNT(*) AS results,
  SUM(IFNULL(retries, 0)) AS retries,
  MAX(IF(retried_in_job OR passed_on_rerun, day, NULL)) AS last_flaky_day,
  ARRAY_AGG(IF(passed_on_rerun, run_id, NULL) IGNORE NULLS ORDER BY day DESC LIMIT 10) AS rerun_ids
FROM `${dataset}.test_facts`
WHERE day >= DATE_SUB(CURRENT_DATE(), INTERVAL 30 DAY)
GROUP BY 1, 2, 3, 4, 5
HAVING flaky_results > 0
