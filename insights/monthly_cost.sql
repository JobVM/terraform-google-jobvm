-- JobVM insights: the cost of each
-- UTC month, repository and workflow, for a finance report and for the
-- "saved against GitHub-hosted" number.
--
-- est_usd is the list price estimate of the VMs that ran the jobs;
-- real_cost_usd is the billing export (NULL when it is not joined).
-- saved_vs_github_usd: github_usd (the GitHub-hosted price of the job
-- minutes) minus the real cost, or minus the estimate when a job has no
-- real cost. The waste columns: the cost of failed and cancelled jobs,
-- of flaky attempts (rerun_facts), and of VMs that ran no job.
--
-- The cost by the kind of the sender (person, bot, coding_agent; the
-- controller finds the kind from the GitHub sender). A job before the change has no kind: it is in
-- none of the three columns.
--
-- energy_wh and co2e_g are the sums of the carbon estimate of the
-- jobs (https://jobvm.dev/docs/optimize "Carbon estimate"): an estimate from a power
-- model, location-based, not the Carbon Footprint report of Google.
--
-- A row with repo NULL has the cost lines that no job got: the VMs with
-- no job ID in the cost line (for example a pool VM). The job columns of
-- that row are 0.
WITH
j AS (
  SELECT
    DATE_TRUNC(day, MONTH) AS month,
    owner,
    repo,
    workflow,
    COUNT(*) AS jobs,
    SUM(job_ms) / 60000 AS job_minutes,
    SUM(est_usd) AS est_usd,
    SUM(real_cost_usd) AS real_cost_usd,
    SUM(github_usd) AS github_usd,
    SUM(github_usd - IFNULL(real_cost_usd, IFNULL(est_usd, 0))) AS saved_vs_github_usd,
    SUM(IF(conclusion IN ('failure', 'timed_out', 'startup_failure'), est_usd, 0)) AS failed_est_usd,
    SUM(IF(conclusion = 'cancelled', est_usd, 0)) AS cancelled_est_usd,
    SUM(unused_vm_usd) AS unused_vm_usd,
    SUM(IF(actor_kind = 'person', est_usd, 0)) AS person_est_usd,
    SUM(IF(actor_kind = 'bot', est_usd, 0)) AS bot_est_usd,
    SUM(IF(actor_kind = 'coding_agent', est_usd, 0)) AS coding_agent_est_usd,
    SUM(IF(actor_kind = 'coding_agent', job_ms, 0)) / 60000 AS coding_agent_minutes,
    SUM(IF(actor_kind = 'coding_agent' AND conclusion = 'cancelled', est_usd, 0)) AS coding_agent_cancelled_est_usd,
    SUM(energy_wh) AS energy_wh,
    SUM(co2e_g) AS co2e_g
  FROM `${dataset}.job_facts`
  GROUP BY 1, 2, 3, 4
),
r AS (
  SELECT DATE_TRUNC(day, MONTH) AS month, repo, workflow,
    SUM(IF(flaky, est_usd, 0)) AS flaky_est_usd,
    SUM(IF(flaky, rerun_wait_ms, 0)) / 60000 AS flaky_wait_minutes
  FROM `${dataset}.rerun_facts`
  GROUP BY 1, 2, 3
),
n AS (
  SELECT DATE_TRUNC(day, MONTH) AS month, SUM(est_usd) AS est_usd, SUM(vm_seconds) / 3600 AS vm_hours
  FROM `${dataset}.cost_lines`
  WHERE job_id IS NULL
  GROUP BY 1
)
SELECT
  j.month,
  j.owner,
  j.repo,
  j.workflow,
  j.jobs,
  j.job_minutes,
  j.est_usd,
  j.real_cost_usd,
  j.github_usd,
  j.saved_vs_github_usd,
  j.failed_est_usd,
  j.cancelled_est_usd,
  IFNULL(r.flaky_est_usd, 0) AS flaky_est_usd,
  IFNULL(r.flaky_wait_minutes, 0) AS flaky_wait_minutes,
  j.unused_vm_usd,
  CAST(NULL AS FLOAT64) AS no_job_vm_hours,
  j.person_est_usd,
  j.bot_est_usd,
  j.coding_agent_est_usd,
  j.coding_agent_minutes,
  j.coding_agent_cancelled_est_usd,
  j.energy_wh,
  j.co2e_g
FROM j
LEFT JOIN r USING (month, repo, workflow)
UNION ALL
SELECT
  month, NULL, NULL, NULL, 0, 0, est_usd, NULL, NULL, NULL, 0, 0, 0, 0, 0, vm_hours, 0, 0, 0, 0, 0, NULL, NULL
FROM n
