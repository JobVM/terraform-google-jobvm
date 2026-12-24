-- JobVM insights: the Cloud NAT records
-- of the install. One row for each UTC day, region and NAT gateway (the
-- events project.nat; the controller reads the free Cloud Monitoring
-- metrics of the gateways once an hour).
--
-- dropped_no_ports is the count of sent packets that the gateway dropped
-- because a VM had no free NAT port or address (reason OUT_OF_RESOURCES);
-- dropped_conflict has the reason ENDPOINT_INDEPENDENCE_CONFLICT.
-- alloc_failed_windows counts the read windows with a failed NAT
-- allocation (nat_allocation_failed). port_usage_max is the largest count
-- of connections of one VM to one endpoint (IP and port): near the
-- min_ports_per_vm of the gateway (1024 in terraform/main.tf), new
-- connections to that endpoint fail.
--
-- The job columns come from the events job.project_records of the same
-- day and gateway (late data: the read comes up to 70 minutes after the
-- job): the jobs with drops, their drops, and the jobs of them that did
-- not pass (job_facts: a conclusion other than success, or a failure
-- class).
WITH
g AS (
  SELECT
    day,
    JSON_VALUE(details, '$.region') AS region,
    JSON_VALUE(details, '$.gateway') AS gateway,
    COUNT(*) AS windows,
    COUNTIF(reason = 'nat_drops') AS windows_with_drops,
    SUM(LAX_INT64(details.window_s)) AS window_s,
    SUM(LAX_INT64(details.dropped_no_ports)) AS dropped_no_ports,
    SUM(LAX_INT64(details.dropped_conflict)) AS dropped_conflict,
    COUNTIF(IFNULL(LAX_BOOL(details.alloc_failed), FALSE)) AS alloc_failed_windows,
    MAX(LAX_INT64(details.port_usage_max)) AS port_usage_max
  FROM `${dataset}.events`
  WHERE event = 'project.nat' AND reason IN ('ok', 'nat_drops')
  GROUP BY day, region, gateway
),
jr AS (
  SELECT
    day,
    REGEXP_EXTRACT(zone, r'^(.*)-[a-z]$') AS region,
    JSON_VALUE(details, '$.nat_gateway') AS gateway,
    job_id,
    SUM(LAX_INT64(details.nat_dropped_no_ports)) AS drops,
    MAX(LAX_INT64(details.nat_port_usage_max)) AS port_usage_max
  FROM `${dataset}.events`
  WHERE event = 'job.project_records' AND LAX_INT64(details.nat_dropped_no_ports) > 0
  GROUP BY day, region, gateway, job_id
),
j AS (
  SELECT
    jr.day, jr.region, jr.gateway,
    COUNT(DISTINCT jr.job_id) AS jobs_with_drops,
    SUM(jr.drops) AS job_drops,
    COUNT(DISTINCT IF(IFNULL(f.conclusion, 'success') != 'success' OR f.failure_class IS NOT NULL, jr.job_id, NULL)) AS failed_jobs_with_drops
  FROM jr
  LEFT JOIN (SELECT job_id, ANY_VALUE(conclusion) AS conclusion, ANY_VALUE(failure_class) AS failure_class
             FROM `${dataset}.job_facts` GROUP BY job_id) f USING (job_id)
  GROUP BY jr.day, jr.region, jr.gateway
)
SELECT
  g.*,
  IFNULL(j.jobs_with_drops, 0) AS jobs_with_drops,
  IFNULL(j.job_drops, 0) AS job_drops,
  IFNULL(j.failed_jobs_with_drops, 0) AS failed_jobs_with_drops
FROM g
LEFT JOIN j USING (day, region, gateway)
