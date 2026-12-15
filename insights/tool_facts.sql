-- JobVM insights: the CPU time of
-- each tool of each job (at most 8 tools, eBPF plugin; https://jobvm.dev/docs/ebpf
-- "Steps and tools"). A tool owns its process subtree: go, npm, docker,
-- apt, pip, java, cargo, gcc, ...
SELECT
  f.day,
  f.ended_at,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.machine_type,
  f.job_ms,
  JSON_VALUE(t, '$.tool') AS tool,
  LAX_INT64(t.cpu_ms) AS cpu_ms,
  LAX_INT64(t.procs) AS procs
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.health, '$.tools')) AS t
