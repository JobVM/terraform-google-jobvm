-- JobVM insights (https://jobvm.dev/docs/ebpf, "Job profile"): the package install time
-- of each package manager in each step of a job (apt, npm, pnpm, yarn,
-- pip, uv, poetry, go, maven, gradle, cargo, gem, composer, dotnet). The
-- plugin finds an install command in the exec trace; wall_ms is the sum
-- of their wall times, cpu_ms the CPU time of their process trees and rx
-- the TCP bytes that they received. For maven and gradle the command is
-- the whole build: the dependency download is only a part of it.
SELECT
  f.day,
  f.ended_at,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.machine_type,
  JSON_VALUE(k, '$.mgr') AS manager,
  JSON_VALUE(k, '$.step') AS step,
  LAX_INT64(k.n) AS commands,
  LAX_INT64(k.wall_ms) AS wall_ms,
  LAX_INT64(k.cpu_ms) AS cpu_ms,
  LAX_INT64(k.rx) AS rx_bytes,
  LAX_INT64(k.tx) AS tx_bytes
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.profile, '$.pkgs')) AS k
