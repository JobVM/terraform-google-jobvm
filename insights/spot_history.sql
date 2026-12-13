-- JobVM insights: the spot history of
-- Google. One row for each UTC day of a read, zone and machine type (the
-- events spot.history; the controller reads the history once a day).
--
-- rate_30d, rate_7d, rate_last and rate_max are the daily preemption
-- rates of Google (0 to 1): preempted spot VMs divided by the spot VMs
-- that stopped on that day, for all customers of Google. rates has the
-- daily values, oldest first. price_usd_hour is the spot list price of
-- the region on the day of the read.
--
-- The install columns compare the rate of Google with the spot jobs of
-- this install in the same zone and machine type in the 30 days before
-- the read: spot_jobs_30d (jobs with a timeline on a spot VM) and
-- preempted_jobs_30d (jobs with the failure class preempted or a
-- vm.preempted event). A rate of the install far above the rate of Google
-- points to the job length or the hour, not to the zone.
WITH
h AS (
  SELECT
    day,
    timestamp AS read_at,
    JSON_VALUE(details, '$.region') AS region,
    zone,
    machine_type,
    LAX_INT64(details.days) AS days,
    LAX_FLOAT64(details.rate_30d) AS rate_30d,
    LAX_FLOAT64(details.rate_7d) AS rate_7d,
    LAX_FLOAT64(details.rate_last) AS rate_last,
    LAX_FLOAT64(details.rate_max) AS rate_max,
    ARRAY(SELECT LAX_FLOAT64(r) FROM UNNEST(JSON_QUERY_ARRAY(details, '$.rates')) AS r) AS rates,
    SAFE_CAST(JSON_VALUE(details, '$.first_day') AS DATE) AS first_day,
    SAFE_CAST(JSON_VALUE(details, '$.last_day') AS DATE) AS last_day,
    LAX_FLOAT64(details.price_usd_hour) AS price_usd_hour,
    SAFE_CAST(JSON_VALUE(details, '$.price_since') AS TIMESTAMP) AS price_since,
    LAX_INT64(details.price_changes_30d) AS price_changes_30d
  FROM `${dataset}.events`
  WHERE event = 'spot.history' AND reason = 'ok' AND zone IS NOT NULL
  -- Two controller instances can read on one day: keep the last read.
  QUALIFY ROW_NUMBER() OVER (PARTITION BY day, zone, machine_type ORDER BY timestamp DESC) = 1
),
j AS (
  SELECT day, zone, machine_type,
    COUNT(*) AS jobs,
    COUNTIF(failure_class = 'preempted' OR preemptions > 0) AS preempted
  FROM `${dataset}.job_facts`
  WHERE spot AND zone IS NOT NULL
  GROUP BY day, zone, machine_type
),
-- The spot jobs of the install in the 30 days up to each read.
i AS (
  SELECT h.day, h.zone, h.machine_type, SUM(j.jobs) AS jobs, SUM(j.preempted) AS preempted
  FROM h
  JOIN j
    ON j.zone = h.zone AND j.machine_type = h.machine_type
    AND j.day BETWEEN DATE_SUB(h.day, INTERVAL 29 DAY) AND h.day
  GROUP BY h.day, h.zone, h.machine_type
)
SELECT
  h.*,
  IFNULL(i.jobs, 0) AS spot_jobs_30d,
  IFNULL(i.preempted, 0) AS preempted_jobs_30d,
  SAFE_DIVIDE(i.preempted, i.jobs) AS install_preempt_share_30d
FROM h
LEFT JOIN i USING (day, zone, machine_type)
