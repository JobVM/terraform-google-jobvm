-- JobVM insights (https://jobvm.dev/docs/ebpf "Build records"): one row for each job, build tool and
-- unit of the job profile. A unit is one of the 10 slowest targets,
-- packages, tasks or Dockerfile steps of the tool. A tool without units
-- (sccache, ccache) has one row with no unit. The tool columns (totals,
-- cache counts, hit rate) repeat on each row of the tool. All units of
-- the job are in build.jsonl.gz of the profiles bucket (profile_url).
SELECT
  f.day,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.conclusion,
  f.build_switches,
  JSON_VALUE(t, '$.tool') AS tool,
  JSON_VALUE(t, '$.src') AS source,
  IFNULL(LAX_INT64(t.runs), 0) AS runs,
  IFNULL(LAX_INT64(t.units), 0) AS units,
  IFNULL(LAX_INT64(t.ms), 0) AS tool_ms,
  IFNULL(LAX_INT64(t.wall_ms), 0) AS tool_wall_ms,
  IFNULL(LAX_INT64(t.hits), 0) AS hits,
  IFNULL(LAX_INT64(t.misses), 0) AS misses,
  IFNULL(LAX_INT64(t.uncacheable), 0) AS uncacheable,
  IFNULL(LAX_INT64(t.errors), 0) AS cache_errors,
  LAX_FLOAT64(t.hit_pct) AS hit_pct,
  IFNULL(LAX_INT64(t.failed), 0) AS failed_units,
  LAX_FLOAT64(t.top_pct) AS top_pct,
  IFNULL(LAX_BOOL(t.cut), FALSE) AS cut,
  -- Since 1.2.1 the event has a list (reason_counts), before an object.
  IF(t.reason_counts IS NULL, t.reasons, JSON_OBJECT(
    ARRAY(SELECT JSON_VALUE(r, '$.name') FROM UNNEST(JSON_QUERY_ARRAY(t, '$.reason_counts')) AS r WITH OFFSET AS i WHERE JSON_VALUE(r, '$.name') IS NOT NULL ORDER BY i),
    ARRAY(SELECT IFNULL(LAX_INT64(r.n), 0) FROM UNNEST(JSON_QUERY_ARRAY(t, '$.reason_counts')) AS r WITH OFFSET AS i WHERE JSON_VALUE(r, '$.name') IS NOT NULL ORDER BY i)
  )) AS reasons,
  u_pos + 1 AS unit_rank,
  JSON_VALUE(u, '$.name') AS unit,
  LAX_INT64(u.ms) AS unit_ms,
  JSON_VALUE(u, '$.cache') AS unit_cache,
  IFNULL(LAX_BOOL(u.failed), FALSE) AS unit_failed,
  IFNULL(LAX_INT64(u.n), 1) AS unit_runs,
  f.profile_url
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.profile, '$.build.tools')) AS t
  LEFT JOIN UNNEST(JSON_QUERY_ARRAY(t, '$.top')) AS u WITH OFFSET AS u_pos
