-- JobVM insights: the processes
-- with the most CPU time of each job (at most 10, eBPF plugin). A process
-- has the base name of its executable and args_hash: the first 16 hex
-- characters of the SHA-256 of its redacted arguments. The same command
-- gives the same hash; the command line is not stored.
--
-- A job has no rows here when its eBPF plugin did not run, or when its
-- health report was over 8 KiB and lost the list. A plugin of 1.2.1 or
-- older drops the full list from many jobs with 13 or more steps. A
-- later plugin keeps the first entries of almost all jobs.
SELECT
  f.day,
  f.ended_at,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.machine_type,
  cpu_rank,
  JSON_VALUE(p, '$.step') AS step,
  JSON_VALUE(p, '$.exe') AS exe,
  JSON_VALUE(p, '$.tool') AS tool,
  LAX_INT64(p.cpu_ms) AS cpu_ms,
  LAX_INT64(p.wall_ms) AS wall_ms,
  LAX_INT64(p.exit) AS exit_code,
  LAX_INT64(p.rd) AS disk_read_bytes,
  LAX_INT64(p.wr) AS disk_write_bytes,
  JSON_VALUE(p, '$.args') AS args_hash
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.health, '$.top')) AS p WITH OFFSET AS cpu_rank
