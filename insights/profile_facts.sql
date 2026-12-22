-- JobVM insights (https://jobvm.dev/docs/ebpf, "Job profile"): the functions with the
-- most time of each job and of each step. kind 'cpu' is on-CPU time (the
-- self time of the leaf function, 19 samples a second); kind 'offcpu' is
-- the estimated time that the processes waited (block I/O, network,
-- locks, sleep), with its wait class. step is '' for the job rows. A
-- native function without a symbol is "[<module>]". The names
-- stay in this project; the vendor telemetry reads none of them.
SELECT
  f.day,
  f.ended_at,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.machine_type,
  r.step,
  r.kind,
  r.rank,
  JSON_VALUE(r.x, '$.fn') AS fn,
  JSON_VALUE(r.x, '$.mod') AS module,
  JSON_VALUE(r.x, '$.lang') AS lang,
  JSON_VALUE(r.x, '$.wait') AS wait_class,
  LAX_INT64(r.x.ms) AS ms,
  f.profile_url
FROM `${dataset}.job_facts` f,
  UNNEST(ARRAY_CONCAT(
    ARRAY(SELECT AS STRUCT '' AS step, 'cpu' AS kind, x, rank
      FROM UNNEST(JSON_QUERY_ARRAY(f.profile, '$.cpu.top')) AS x WITH OFFSET AS rank),
    ARRAY(SELECT AS STRUCT '' AS step, 'offcpu' AS kind, x, rank
      FROM UNNEST(JSON_QUERY_ARRAY(f.profile, '$.offcpu.top')) AS x WITH OFFSET AS rank),
    ARRAY(SELECT AS STRUCT JSON_VALUE(s, '$.step') AS step, 'cpu' AS kind, x, rank
      FROM UNNEST(JSON_QUERY_ARRAY(f.profile, '$.steps')) AS s,
        UNNEST(JSON_QUERY_ARRAY(s, '$.cpu')) AS x WITH OFFSET AS rank),
    ARRAY(SELECT AS STRUCT JSON_VALUE(s, '$.step') AS step, 'offcpu' AS kind, x, rank
      FROM UNNEST(JSON_QUERY_ARRAY(f.profile, '$.steps')) AS s,
        UNNEST(JSON_QUERY_ARRAY(s, '$.off')) AS x WITH OFFSET AS rank)
  )) AS r
