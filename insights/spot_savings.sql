-- JobVM insights: the spot saving of
-- each UTC month, repository and workflow, net of the preemptions.
--
-- on_demand_usd is the estimate of the same VM life at the on-demand
-- price (the cost line, https://jobvm.dev/docs/cost-reporting). The
-- saving of a spot job is on_demand_usd minus est_usd. A preempted spot
-- job did work that a re-run does again: its whole estimate is a loss.
-- Its re-run is a job of its own, with its own row in job_facts.
--
--   spot_saved_usd     the saving of the spot jobs with no preemption
--   preempted_est_usd  the estimate of the preempted spot jobs (the loss)
--   net_saved_usd      spot_saved_usd minus preempted_est_usd
--   rerun_minutes      the job minutes of the re-runs of the preempted
--                      jobs (rerun_facts), and rerun_wait_minutes the
--                      wait from the end of the preempted attempt to the
--                      end of its re-run
--
-- A spot job with no on-demand estimate (a VM of a controller before the
-- field on_demand_usd) does not count in the saving: spot_jobs_no_price
-- counts them. The values are list price estimates, not the billing
-- export.
WITH
j AS (
  SELECT
    DATE_TRUNC(day, MONTH) AS month,
    owner,
    repo,
    workflow,
    COUNT(*) AS jobs,
    COUNTIF(spot) AS spot_jobs,
    COUNTIF(spot AND on_demand_usd IS NULL) AS spot_jobs_no_price,
    SUM(IF(spot, est_usd, 0)) AS spot_est_usd,
    SUM(IF(spot AND IFNULL(preemptions, 0) = 0, on_demand_usd - est_usd, 0)) AS spot_saved_usd,
    COUNTIF(spot AND preemptions > 0) AS preempted_jobs,
    SUM(IF(spot AND preemptions > 0, est_usd, 0)) AS preempted_est_usd,
    SUM(IF(spot AND preemptions > 0, job_ms, 0)) / 60000 AS preempted_minutes,
    SUM(IF(NOT spot, est_usd, 0)) AS on_demand_est_usd
  FROM `${dataset}.job_facts`
  GROUP BY 1, 2, 3, 4
),
r AS (
  SELECT
    DATE_TRUNC(rf.day, MONTH) AS month,
    rf.repo,
    rf.workflow,
    COUNT(*) AS reruns,
    SUM(rf.rerun_job_ms) / 60000 AS rerun_minutes,
    SUM(rf.rerun_wait_ms) / 60000 AS rerun_wait_minutes,
    SUM(rf.rerun_est_usd) AS rerun_est_usd
  FROM `${dataset}.rerun_facts` rf
  JOIN `${dataset}.job_facts` f USING (job_id)
  WHERE f.spot AND f.preemptions > 0
  GROUP BY 1, 2, 3
)
SELECT
  j.month,
  j.owner,
  j.repo,
  j.workflow,
  j.jobs,
  j.spot_jobs,
  j.spot_jobs_no_price,
  j.spot_est_usd,
  j.spot_saved_usd,
  j.preempted_jobs,
  j.preempted_est_usd,
  j.preempted_minutes,
  j.spot_saved_usd - j.preempted_est_usd AS net_saved_usd,
  IFNULL(r.reruns, 0) AS reruns,
  IFNULL(r.rerun_minutes, 0) AS rerun_minutes,
  IFNULL(r.rerun_wait_minutes, 0) AS rerun_wait_minutes,
  IFNULL(r.rerun_est_usd, 0) AS rerun_est_usd,
  j.on_demand_est_usd
FROM j
LEFT JOIN r USING (month, repo, workflow)
