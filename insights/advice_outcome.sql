-- JobVM insights: the capacity advice score of
-- the first option of a plan against the result of the insert, for the
-- last 30 days. One row for each family, zone, score bucket and rank.
--
-- The score and the rank come from details.advice of launch.start (a
-- spot first option with a fresh advice entry only, https://jobvm.dev/docs/events). The
-- rank is the place of the zone in the advice order of the zones that the
-- plan has for the same machine type (1 is the first).
--
-- The result of a start is the first launch.done or insert launch.fail of
-- the same job after the start and before the next launch.start of the
-- job: success (a VM, maybe from a later option of the plan), quota,
-- stockout (no_capacity), other (not_offered or error), or none (no
-- insert result: the JIT step failed, or the job ended first).
-- first_choice: the VM is in the zone and machine type of the start.
--
-- A high score is a good predictor when success_share and
-- first_choice_share go up with score_bucket.
WITH
l AS (
  SELECT timestamp, job_id, event, reason, zone, machine_type,
    LAX_FLOAT64(details.advice.score) AS score,
    LAX_INT64(details.advice.rank) AS score_rank,
    IF(event = 'launch.start', 0, 1) AS ord
  FROM `${dataset}.events`
  WHERE timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 31 DAY)
    AND job_id > 0
    AND (event = 'launch.start'
      OR (event = 'launch.done' AND reason = 'vm')
      OR (event = 'launch.fail' AND JSON_VALUE(details, '$.step') = 'insert'))
),
-- g: the number of the start of the job that each row belongs to.
s AS (
  SELECT *,
    COUNTIF(event = 'launch.start') OVER (PARTITION BY job_id ORDER BY timestamp, ord ROWS UNBOUNDED PRECEDING) AS g
  FROM l
),
st AS (
  SELECT job_id, g, timestamp, zone, machine_type, score, score_rank
  FROM s
  WHERE event = 'launch.start' AND reason = 'vm' AND score IS NOT NULL
    AND timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY)
),
res AS (
  SELECT job_id, g, ARRAY_AGG(STRUCT(event, reason, zone, machine_type) ORDER BY timestamp LIMIT 1)[OFFSET(0)] AS r
  FROM s
  WHERE event != 'launch.start' AND g > 0
  GROUP BY 1, 2
),
j AS (
  SELECT st.*,
    CASE
      WHEN res.r IS NULL THEN 'none'
      WHEN res.r.event = 'launch.done' THEN 'success'
      WHEN res.r.reason = 'quota' THEN 'quota'
      WHEN res.r.reason = 'no_capacity' THEN 'stockout'
      ELSE 'other'
    END AS outcome,
    COALESCE(res.r.event = 'launch.done' AND res.r.zone = st.zone AND res.r.machine_type = st.machine_type, FALSE) AS first_choice
  FROM st
  LEFT JOIN res USING (job_id, g)
)
SELECT
  REGEXP_EXTRACT(machine_type, r'^[^-]+') AS family,
  REGEXP_EXTRACT(zone, r'^(.+)-[^-]+$') AS region,
  zone,
  LEAST(FLOOR(score * 10), 9) / 10 AS score_bucket,
  score_rank,
  COUNT(*) AS launches,
  COUNTIF(outcome = 'success') AS successes,
  COUNTIF(first_choice) AS first_choice_successes,
  COUNTIF(outcome = 'quota') AS quota_errors,
  COUNTIF(outcome = 'stockout') AS stockouts,
  COUNTIF(outcome = 'other') AS other_errors,
  COUNTIF(outcome = 'none') AS no_result,
  SAFE_DIVIDE(COUNTIF(outcome = 'success'), COUNTIF(outcome != 'none')) AS success_share,
  SAFE_DIVIDE(COUNTIF(first_choice), COUNTIF(outcome != 'none')) AS first_choice_share,
  ROUND(AVG(score), 4) AS avg_score,
  DATE(MIN(timestamp)) AS first_day,
  DATE(MAX(timestamp)) AS last_day
FROM j
GROUP BY family, region, zone, score_bucket, score_rank
