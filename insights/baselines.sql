-- JobVM insights: one baseline for
-- each job key, step, machine type and metric. The base is the 14 days
-- before the last 3 days; "recent" is the last 3 days (today and the 2
-- days before). Each side has the median and the MAD (the median of the
-- absolute deviations from the median). The view regressions reads it.
--
-- Metrics (all on the default branch; a job without branch data counts):
--   job_s            job time of a passed job, s
--   queue_s          job creation to job start, s (all jobs)
--   cost_usd         estimated VM cost of a passed job, USD
--   cache_restore_s  cache restore time of a job that restored bytes, s
--   step_s           wall time of a passed eBPF step, s (step is set)
-- The split by machine type keeps a shape change out of the noise: a
-- new machine type starts a new baseline.
--
-- A step is keyed by step_key of step_facts (the GitHub step name when
-- the join applies, else the eBPF step ID): a new step does not move the
-- baselines of the later steps. step is the most recent eBPF step ID of
-- the key on the base side; recent_step is the one of the recent side.
--
-- The suspect columns are the most common value on each side, and
-- its share: the runner image, the runner, agent and controller versions,
-- the region, the share of jobs with a cache miss, and the median DNS
-- p95 and TCP failure share of the jobs. The CPU platform columns have the most common
-- platform of each side and its share of the jobs with a known platform,
-- and the share of the base platform on the recent side: one machine type
-- can get two CPU generations, so a change of the mix can make a job
-- slower with no change of the code.
WITH
jf AS (
  SELECT * FROM `${dataset}.job_facts`
  WHERE day >= DATE_SUB(CURRENT_DATE(), INTERVAL 17 DAY)
    AND (default_branch IS NULL OR head_branch IS NULL OR head_branch = default_branch)
),
-- The default branch of each repository, for the steps.
db AS (
  SELECT repo, APPROX_TOP_COUNT(default_branch, 1)[SAFE_OFFSET(0)].value AS default_branch
  FROM jf WHERE default_branch IS NOT NULL GROUP BY repo
),
x AS (
  SELECT day, job_id, repo, workflow, job_name, '' AS step, IFNULL(machine_type, '') AS machine_type, 'job_s' AS metric, job_ms / 1000 AS v,
    '' AS step_key, CAST(NULL AS STRING) AS step_name
  FROM jf WHERE conclusion = 'success' AND job_ms > 0
  UNION ALL
  SELECT day, job_id, repo, workflow, job_name, '', IFNULL(machine_type, ''), 'queue_s', queue_to_start_ms / 1000, '', CAST(NULL AS STRING)
  FROM jf WHERE queue_to_start_ms >= 0
  UNION ALL
  SELECT day, job_id, repo, workflow, job_name, '', IFNULL(machine_type, ''), 'cost_usd', est_usd, '', CAST(NULL AS STRING)
  FROM jf WHERE conclusion = 'success' AND est_usd > 0
  UNION ALL
  SELECT day, job_id, repo, workflow, job_name, '', IFNULL(machine_type, ''), 'cache_restore_s', cache_restore_ms / 1000, '', CAST(NULL AS STRING)
  FROM jf WHERE cache_restored_bytes > 0
  UNION ALL
  SELECT s.day, s.job_id, s.repo, s.workflow, s.job_name, s.step, IFNULL(s.machine_type, ''), 'step_s', s.wall_ms / 1000,
    IFNULL(s.step_key, s.step), s.gh_step_name
  FROM `${dataset}.step_facts` s
  LEFT JOIN db USING (repo)
  WHERE s.day >= DATE_SUB(CURRENT_DATE(), INTERVAL 17 DAY)
    AND s.conclusion = 'success' AND s.wall_ms > 0 AND s.step IS NOT NULL
    AND (db.default_branch IS NULL OR s.head_branch IS NULL OR s.head_branch = db.default_branch)
),
w AS (
  SELECT
    x.*,
    IF(x.day >= DATE_SUB(CURRENT_DATE(), INTERVAL 2 DAY), 'recent', 'base') AS side,
    j.image_name, j.runner_version, j.agent_version, j.controller_version, j.region,
    IF(j.cache_lookups > 0, IF(j.cache_misses > 0, 1, 0), NULL) AS cache_miss,
    j.dns_p95_ms, j.tcp_fail_pct, j.cpu_platform
  FROM x
  LEFT JOIN jf j USING (job_id)
),
m AS (
  SELECT *,
    PERCENTILE_CONT(v, 0.5) OVER (PARTITION BY repo, workflow, job_name, step_key, machine_type, metric, side) AS med,
    PERCENTILE_CONT(dns_p95_ms, 0.5) OVER (PARTITION BY repo, workflow, job_name, step_key, machine_type, metric, side) AS dns_med,
    PERCENTILE_CONT(tcp_fail_pct, 0.5) OVER (PARTITION BY repo, workflow, job_name, step_key, machine_type, metric, side) AS tcp_med
  FROM w
),
a AS (
  SELECT *,
    PERCENTILE_CONT(ABS(v - med), 0.5) OVER (PARTITION BY repo, workflow, job_name, step_key, machine_type, metric, side) AS mad
  FROM m
),
-- One row for each key and side.
s AS (
  SELECT
    repo, workflow, job_name, step_key, machine_type, metric, side,
    ARRAY_AGG(step ORDER BY day DESC LIMIT 1)[SAFE_OFFSET(0)] AS step,
    ARRAY_AGG(step_name IGNORE NULLS ORDER BY day DESC LIMIT 1)[SAFE_OFFSET(0)] AS step_name,
    COUNT(*) AS n,
    ANY_VALUE(med) AS med,
    ANY_VALUE(mad) AS mad,
    MIN(day) AS first_day,
    MAX(day) AS last_day,
    APPROX_TOP_COUNT(image_name, 1)[SAFE_OFFSET(0)] AS image_name,
    APPROX_TOP_COUNT(runner_version, 1)[SAFE_OFFSET(0)] AS runner_version,
    APPROX_TOP_COUNT(agent_version, 1)[SAFE_OFFSET(0)] AS agent_version,
    APPROX_TOP_COUNT(controller_version, 1)[SAFE_OFFSET(0)] AS controller_version,
    APPROX_TOP_COUNT(region, 1)[SAFE_OFFSET(0)] AS region,
    AVG(cache_miss) AS cache_miss_share,
    ANY_VALUE(dns_med) AS dns_p95_ms,
    ANY_VALUE(tcp_med) AS tcp_fail_pct,
    APPROX_TOP_COUNT(cpu_platform, 5) AS cpu_platforms,
    COUNTIF(cpu_platform IS NOT NULL) AS platform_n
  FROM a
  GROUP BY repo, workflow, job_name, step_key, machine_type, metric, side
)
SELECT
  b.repo, b.workflow, b.job_name, b.step, b.machine_type, b.metric,
  b.n AS base_n, b.med AS base_median, b.mad AS base_mad, b.first_day AS base_from, b.last_day AS base_to,
  IFNULL(r.n, 0) AS recent_n, r.med AS recent_median, r.mad AS recent_mad, r.first_day AS recent_from, r.last_day AS recent_to,
  r.med - b.med AS change,
  SAFE_DIVIDE(r.med - b.med, b.med) AS change_share,
  -- The change in units of the robust standard deviation (1.4826 MAD).
  -- A base with no spread gives NULL.
  SAFE_DIVIDE(r.med - b.med, 1.4826 * b.mad) AS score,
  -- Suspects: the top value of each side and its share.
  b.image_name.value AS base_image_name, SAFE_DIVIDE(b.image_name.count, b.n) AS base_image_share,
  r.image_name.value AS recent_image_name, SAFE_DIVIDE(r.image_name.count, r.n) AS recent_image_share,
  b.runner_version.value AS base_runner_version, r.runner_version.value AS recent_runner_version,
  SAFE_DIVIDE(r.runner_version.count, r.n) AS recent_runner_share,
  b.agent_version.value AS base_agent_version, r.agent_version.value AS recent_agent_version,
  SAFE_DIVIDE(r.agent_version.count, r.n) AS recent_agent_share,
  b.controller_version.value AS base_controller_version, r.controller_version.value AS recent_controller_version,
  SAFE_DIVIDE(r.controller_version.count, r.n) AS recent_controller_share,
  b.region.value AS base_region, r.region.value AS recent_region, SAFE_DIVIDE(r.region.count, r.n) AS recent_region_share,
  b.cache_miss_share AS base_cache_miss_share, r.cache_miss_share AS recent_cache_miss_share,
  b.dns_p95_ms AS base_dns_p95_ms, r.dns_p95_ms AS recent_dns_p95_ms,
  b.tcp_fail_pct AS base_tcp_fail_pct, r.tcp_fail_pct AS recent_tcp_fail_pct,
  bp.value AS base_cpu_platform, SAFE_DIVIDE(bp.count, b.platform_n) AS base_cpu_platform_share,
  rp.value AS recent_cpu_platform, SAFE_DIVIDE(rp.count, r.platform_n) AS recent_cpu_platform_share,
  SAFE_DIVIDE(IFNULL((SELECT c.count FROM UNNEST(r.cpu_platforms) c WHERE c.value = bp.value), 0), NULLIF(r.platform_n, 0))
    AS recent_base_platform_share,
  -- The new columns go to the end.
  b.step_key,
  IFNULL(r.step_name, b.step_name) AS step_name,
  r.step AS recent_step
FROM s b
LEFT JOIN s r
  ON r.side = 'recent' AND r.repo = b.repo AND r.workflow = b.workflow AND r.job_name = b.job_name
  AND r.step_key = b.step_key AND r.machine_type = b.machine_type AND r.metric = b.metric
LEFT JOIN UNNEST([(SELECT c FROM UNNEST(b.cpu_platforms) c WHERE c.value IS NOT NULL ORDER BY c.count DESC LIMIT 1)]) bp
LEFT JOIN UNNEST([(SELECT c FROM UNNEST(r.cpu_platforms) c WHERE c.value IS NOT NULL ORDER BY c.count DESC LIMIT 1)]) rp
WHERE b.side = 'base'
