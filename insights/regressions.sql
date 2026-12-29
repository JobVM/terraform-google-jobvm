-- JobVM insights: the baselines of
-- the view baselines with a regression in the last 3 days, with the
-- impact for 30 days and a list of suspects.
--
-- A regression: 10 or more base values, 5 or more recent values, and the
-- recent median is higher than the base median by all of:
--   - 3 robust standard deviations (3 x 1.4826 MAD of the base),
--   - 20 % of the base median,
--   - a minimum for the metric: job_s and queue_s 30 s, step_s 15 s,
--     cache_restore_s 10 s, cost_usd 0.001 USD.
-- The limits are first values. They are not tuned on real installs.
--
-- Suspects (deterministic, no model): a cause is a suspect when its
-- value changed between the two sides:
--   image       the most common runner image changed, and it is on half
--               or more of the recent jobs
--   runner      the same for the runner version
--   agent       the same for the agent version
--   controller  the same for the controller version
--   region      the same for the region
--   cpu_platform  the most common CPU platform changed and it is on half
--               or more of the recent jobs with a known platform, or the
--               share of the base platform changed by 25 points
--   setting     a config.change event of the install in the recent days
--   cache       the share of jobs with a cache miss grew by 25 points
--   outside_host  the median DNS p95 doubled and grew by 50 ms, or the
--               median TCP failure share grew by 5 points
WITH
c AS (
  SELECT COUNT(*) AS changes
  FROM `${dataset}.events`
  WHERE event = 'config.change' AND reason IN ('version', 'settings')
    AND timestamp >= TIMESTAMP(DATE_SUB(CURRENT_DATE(), INTERVAL 2 DAY))
),
r AS (
  SELECT b.*
  FROM `${dataset}.baselines` b
  WHERE b.base_n >= 10 AND b.recent_n >= 5
    AND b.change > GREATEST(
      3 * 1.4826 * IFNULL(b.base_mad, 0),
      0.2 * b.base_median,
      CASE b.metric WHEN 'step_s' THEN 15 WHEN 'cache_restore_s' THEN 10 WHEN 'cost_usd' THEN 0.001 ELSE 30 END)
)
SELECT
  r.* EXCEPT (step_key, step_name, recent_step),
  -- The recent jobs scaled to 30 days (the recent side has 3 days).
  r.recent_n * 10 AS jobs_30d,
  IF(r.metric = 'cost_usd', NULL, r.change * r.recent_n * 10 / 60) AS minutes_30d,
  IF(r.metric = 'cost_usd', r.change * r.recent_n * 10, NULL) AS usd_30d,
  ARRAY(
    SELECT s FROM UNNEST([
      IF(r.recent_image_name IS DISTINCT FROM r.base_image_name AND r.recent_image_share >= 0.5, 'image', NULL),
      -- A version that is not known (NULL) is not a change.
      IF(r.recent_runner_version != r.base_runner_version AND r.recent_runner_share >= 0.5, 'runner', NULL),
      IF(r.recent_agent_version IS DISTINCT FROM r.base_agent_version AND r.recent_agent_share >= 0.5, 'agent', NULL),
      IF(r.recent_controller_version IS DISTINCT FROM r.base_controller_version AND r.recent_controller_share >= 0.5, 'controller', NULL),
      IF(r.recent_region IS DISTINCT FROM r.base_region AND r.recent_region_share >= 0.5, 'region', NULL),
      IF((r.recent_cpu_platform IS DISTINCT FROM r.base_cpu_platform AND r.recent_cpu_platform_share >= 0.5
          AND r.base_cpu_platform IS NOT NULL)
        OR ABS(r.base_cpu_platform_share - r.recent_base_platform_share) >= 0.25, 'cpu_platform', NULL),
      IF(c.changes > 0, 'setting', NULL),
      IF(r.recent_cache_miss_share - r.base_cache_miss_share >= 0.25, 'cache', NULL),
      IF((r.recent_dns_p95_ms > 2 * r.base_dns_p95_ms AND r.recent_dns_p95_ms - r.base_dns_p95_ms >= 50)
        OR r.recent_tcp_fail_pct - r.base_tcp_fail_pct >= 5, 'outside_host', NULL)
    ]) AS s
    WHERE s IS NOT NULL
  ) AS suspects,
  -- The new columns of baselines go to the end.
  r.step_key,
  r.step_name,
  r.recent_step
FROM r
CROSS JOIN c
