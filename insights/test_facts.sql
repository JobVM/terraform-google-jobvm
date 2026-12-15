-- JobVM insights (opt-in insights_tests): one row for each test result of a job. The rows come
-- from test_results: the controller loads the tests.json files of the
-- profiles bucket (the failed tests and the 50 slowest tests of each job)
-- once an hour. A passed test that is not in the 50 slowest of its job has
-- no row. The job columns come from job_facts (the profile folder).
--
-- Flaky results:
--   retried_in_job: the test passed after failed tries in the same job
--     (Surefire and Failsafe rerunFailingTestsCount).
--   passed_on_rerun: the test failed, and a later attempt of the same run
--     and job passed (a re-run).
--
-- Test names can show internal product names. They stay in this project.
WITH
passes AS (
  SELECT run_id, repo, workflow, job_name, MIN(run_attempt) AS first_pass_attempt
  FROM `${dataset}.job_facts`
  WHERE conclusion = 'success' AND run_id IS NOT NULL AND run_attempt IS NOT NULL
  GROUP BY 1, 2, 3, 4
)
SELECT
  t.day,
  j.job_id,
  j.run_id,
  j.run_attempt,
  j.repo,
  j.workflow,
  j.job_name,
  j.conclusion AS job_conclusion,
  j.head_sha,
  j.head_branch,
  t.suite,
  t.name AS test_name,
  t.file,
  t.time_ms,
  t.result,
  t.retries,
  t.source,
  t.truncated,
  t.result = 'passed' AND IFNULL(t.retries, 0) > 0 AS retried_in_job,
  t.result IN ('failed', 'error') AND IFNULL(p.first_pass_attempt > j.run_attempt, FALSE) AS passed_on_rerun,
  t.profile_url,
  t.vm
FROM `${dataset}.test_results` t
LEFT JOIN `${dataset}.job_facts` j
  ON j.profile_url = t.profile_url
  AND j.day BETWEEN DATE_SUB(t.day, INTERVAL 1 DAY) AND DATE_ADD(t.day, INTERVAL 8 DAY)
LEFT JOIN passes p
  ON p.run_id = j.run_id AND p.repo = j.repo AND p.workflow = j.workflow AND p.job_name = j.job_name
