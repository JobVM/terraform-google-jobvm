-- JobVM insights: the ledger of the
-- automatic decisions of the controller. One row for each UTC day,
-- decision event and reason: what each loop did, the jobs that it
-- changed, and what those jobs did after it.
--
-- Decisions: launch.cpu_auto (vCPU count from the history), launch.disk
-- (disk class), launch.optimize (the plan order of auto mode),
-- launch.hedge (a second VM for a slow insert), launch.failover (a VM in
-- another region for a slow start), launch.prestart (a VM for a predicted
-- job), launch.advice (the capacity advice), spot.flip and launch.brake.
--
-- usd: the cost that the event itself names (the cost of a pre-start VM
-- that got no job). unused_vm_usd: the cost of the VMs that the jobs of
-- the decision did not use (for example the VM that lost a hedge), from
-- job_facts. The outcome columns (oom_jobs, failed_jobs, infra_failures)
-- are the signals of a bad decision; a revert is not automatic (it needs
-- a decision of the operator, part 9 of the design).
WITH
d AS (
  SELECT day, event AS decision, reason, job_id, LAX_FLOAT64(details.cost_usd) AS usd,
    LAX_FLOAT64(details.braked_s) AS braked_s
  FROM `${dataset}.events`
  WHERE event IN ('launch.cpu_auto', 'launch.disk', 'launch.optimize', 'launch.hedge', 'launch.failover',
    'launch.prestart', 'launch.advice', 'spot.flip', 'launch.brake')
),
-- One row for each job and decision, so a job with two events of one
-- decision counts once in the job columns.
dj AS (
  SELECT DISTINCT day, decision, reason, job_id FROM d WHERE job_id IS NOT NULL AND job_id > 0
),
o AS (
  SELECT
    dj.day, dj.decision, dj.reason,
    COUNT(f.job_id) AS ended_jobs,
    COUNTIF(f.oom_kills > 0 AND IFNULL(f.oom_cause, '') != 'limit') AS oom_jobs,
    COUNTIF(f.conclusion IN ('failure', 'timed_out', 'startup_failure')) AS failed_jobs,
    COUNTIF(f.infra_failure) AS infra_failures,
    SUM(f.job_ms) / 60000 AS job_minutes,
    SUM(f.est_usd) AS est_usd,
    SUM(f.unused_vm_usd) AS unused_vm_usd,
    APPROX_QUANTILES(f.cpu_p95_pm, 100)[SAFE_OFFSET(50)] / 10 AS cpu_p95_pct_p50
  FROM dj
  LEFT JOIN `${dataset}.job_facts` f USING (job_id)
  GROUP BY 1, 2, 3
),
e AS (
  SELECT day, decision, reason,
    COUNT(*) AS events,
    COUNT(DISTINCT IF(job_id > 0, job_id, NULL)) AS jobs,
    SUM(usd) AS usd,
    SUM(braked_s) AS braked_s
  FROM d
  GROUP BY 1, 2, 3
)
SELECT
  e.day,
  e.decision,
  e.reason,
  e.events,
  e.jobs,
  e.usd,
  e.braked_s,
  IFNULL(o.ended_jobs, 0) AS ended_jobs,
  IFNULL(o.oom_jobs, 0) AS oom_jobs,
  IFNULL(o.failed_jobs, 0) AS failed_jobs,
  IFNULL(o.infra_failures, 0) AS infra_failures,
  o.job_minutes,
  o.est_usd,
  o.unused_vm_usd,
  o.cpu_p95_pct_p50
FROM e
LEFT JOIN o USING (day, decision, reason)
