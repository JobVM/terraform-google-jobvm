-- JobVM insights: the data coverage of
-- each UTC day. GitHub is the truth for the job count: webhook_jobs is the
-- count of jobs with a "completed" webhook. The other counts are the jobs
-- with each record. A share below 100 % means lost or late lines, or a
-- source that is off (for example no eBPF plugin: no health, no steps).
-- The doctor check gcp.insights-coverage reads this view.
--
-- Shares:
--   timeline_pct: job.timeline lines for each completed webhook.
--   usage, health, cost, real cost, steps, profile: of the VM jobs (jobs
--   with a VM in the timeline; a worker pool job and a job with no
--   runner have no VM).
-- profile_jobs counts the job profile, not health.top: the eBPF plugin
-- drops health.top from a large health report. steps_cut_jobs counts the
-- health reports that do not have all steps (size limit). The doctor
-- check uses this column to know a view that is older than 1.2.1.
WITH
w AS (
  SELECT day, COUNT(DISTINCT job_id) AS webhook_jobs
  FROM `${dataset}.events`
  WHERE event = 'webhook.received' AND reason = 'completed' AND job_id > 0
  GROUP BY day
),
f AS (
  SELECT
    day,
    COUNT(*) AS timeline_jobs,
    COUNTIF(timeline = 'no_runner') AS no_runner_jobs,
    COUNTIF(vm IS NOT NULL) AS vm_jobs,
    COUNTIF(vm IS NOT NULL AND vcpus IS NOT NULL) AS usage_jobs,
    COUNTIF(vm IS NOT NULL AND health IS NOT NULL) AS health_jobs,
    COUNTIF(vm IS NOT NULL AND est_usd IS NOT NULL) AS cost_jobs,
    COUNTIF(vm IS NOT NULL AND real_cost_usd IS NOT NULL) AS real_cost_jobs,
    COUNTIF(vm IS NOT NULL AND ARRAY_LENGTH(JSON_QUERY_ARRAY(health, '$.steps')) > 0) AS steps_jobs,
    COUNTIF(vm IS NOT NULL AND profile IS NOT NULL) AS profile_jobs,
    COUNTIF(vm IS NOT NULL AND LAX_BOOL(health.steps_cut)) AS steps_cut_jobs,
    COUNTIF(timeline = 'partial') AS partial_jobs
  FROM `${dataset}.job_facts`
  GROUP BY day
)
SELECT
  day,
  '${install}' AS install,
  IFNULL(w.webhook_jobs, 0) AS webhook_jobs,
  IFNULL(f.timeline_jobs, 0) AS timeline_jobs,
  IFNULL(f.vm_jobs, 0) AS vm_jobs,
  IFNULL(f.no_runner_jobs, 0) AS no_runner_jobs,
  IFNULL(f.partial_jobs, 0) AS partial_jobs,
  IFNULL(f.usage_jobs, 0) AS usage_jobs,
  IFNULL(f.health_jobs, 0) AS health_jobs,
  IFNULL(f.cost_jobs, 0) AS cost_jobs,
  IFNULL(f.real_cost_jobs, 0) AS real_cost_jobs,
  IFNULL(f.steps_jobs, 0) AS steps_jobs,
  IFNULL(f.profile_jobs, 0) AS profile_jobs,
  IFNULL(f.steps_cut_jobs, 0) AS steps_cut_jobs,
  ROUND(100 * SAFE_DIVIDE(f.timeline_jobs, w.webhook_jobs), 1) AS timeline_pct,
  ROUND(100 * SAFE_DIVIDE(f.usage_jobs, f.vm_jobs), 1) AS usage_pct,
  ROUND(100 * SAFE_DIVIDE(f.health_jobs, f.vm_jobs), 1) AS health_pct,
  ROUND(100 * SAFE_DIVIDE(f.cost_jobs, f.vm_jobs), 1) AS cost_pct,
  ROUND(100 * SAFE_DIVIDE(f.real_cost_jobs, f.vm_jobs), 1) AS real_cost_pct,
  ROUND(100 * SAFE_DIVIDE(f.steps_jobs, f.vm_jobs), 1) AS steps_pct,
  ROUND(100 * SAFE_DIVIDE(f.profile_jobs, f.vm_jobs), 1) AS profile_pct
FROM w
FULL OUTER JOIN f USING (day)
