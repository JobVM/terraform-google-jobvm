-- JobVM insights: one row for each
-- step of a job with the eBPF plugin (the health report, https://jobvm.dev/docs/ebpf).
-- A step is a direct child process of Runner.Worker; its ID is
-- GITHUB_ACTION (for example __run_2 or actions/checkout). PSI values are
-- for the whole VM in the time of the step. The timing fields need the
-- plugin of the insights release; an older plugin gives NULL.
-- $${jf} is the view job_facts, or the rows of job_facts_table of the
-- days that the scheduled query writes (terraform/insights.tf).
WITH x AS (
  SELECT
    f,
    s,
    step_index,
    -- The profile row of the same step ID (the first one).
    (SELECT p FROM UNNEST(JSON_QUERY_ARRAY(f.profile, '$.steps')) AS p
      WHERE JSON_VALUE(p, '$.step') = JSON_VALUE(s, '$.step') LIMIT 1) AS p
  FROM ${jf} f,
    UNNEST(JSON_QUERY_ARRAY(f.health, '$.steps')) AS s WITH OFFSET AS step_index
)
SELECT
  f.day,
  f.ended_at,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.conclusion,
  f.head_sha,
  f.head_branch,
  f.machine_type,
  f.vcpus,
  f.spot,
  JSON_VALUE(s, '$.step') AS step,
  step_index,
  JSON_VALUE(s, '$.exe') AS exe,
  LAX_INT64(s.start_ms) AS start_ms,
  LAX_INT64(s.wall_ms) AS wall_ms,
  LAX_INT64(s.cpu_ms) AS cpu_ms,
  LAX_INT64(s.procs) AS procs,
  LAX_INT64(s.exit) AS exit_code,
  -- CPU use of the step: 1.0 = all vCPUs busy for the whole step.
  SAFE_DIVIDE(LAX_INT64(s.cpu_ms), LAX_INT64(s.wall_ms) * f.vcpus) AS cpu_share,
  LAX_INT64(s.n) AS samples,
  LAX_FLOAT64(s.psi.cpu_some[0]) AS psi_cpu_some_p95,
  LAX_FLOAT64(s.psi.mem_some[0]) AS psi_mem_some_p95,
  LAX_FLOAT64(s.psi.mem_full[0]) AS psi_mem_full_p95,
  LAX_FLOAT64(s.psi.io_some[0]) AS psi_io_some_p95,
  LAX_FLOAT64(s.psi.io_full[0]) AS psi_io_full_p95,
  LAX_INT64(s.stall_ms.cpu_some) AS stall_cpu_some_ms,
  LAX_INT64(s.stall_ms.mem_full) AS stall_mem_full_ms,
  LAX_INT64(s.stall_ms.io_full) AS stall_io_full_ms,
  LAX_FLOAT64(s.disk.await_p95_ms) AS disk_await_p95_ms,
  LAX_FLOAT64(s.disk.util_p95_pct) AS disk_util_p95_pct,
  LAX_INT64(s.dns.n) AS dns_lookups,
  LAX_INT64(s.dns.fail) AS dns_failures,
  LAX_INT64(s.dns.nx) AS dns_nxdomain,
  LAX_INT64(s.dns.timeout) AS dns_timeouts,
  LAX_FLOAT64(s.dns.p95_ms) AS dns_p95_ms,
  LAX_INT64(s.tcp.n) AS tcp_connections,
  LAX_INT64(s.tcp.fail) AS tcp_failures,
  LAX_INT64(s.tcp.resets) AS tcp_resets,
  LAX_INT64(s.tcp.retrans) AS tcp_retrans,
  LAX_INT64(s.tcp.segs) AS tcp_segs,
  LAX_FLOAT64(s.tcp.connect_p95_ms) AS tcp_connect_p95_ms,
  LAX_INT64(s.tx) AS tx_bytes,
  LAX_INT64(s.rx) AS rx_bytes,
  -- The job profile of the step (https://jobvm.dev/docs/ebpf, "Job profile"); NULL
  -- without the profile.
  LAX_INT64(p.cpu_ms) AS cpu_profile_ms,
  LAX_INT64(p.off_ms) AS offcpu_ms,
  p.waits AS offcpu_waits_ms, -- JSON: ms by wait class (io, net, lock, ...)
  LAX_FLOAT64(p.runq_p95_us) AS runq_p95_us,
  LAX_FLOAT64(p.steal_pct) AS steal_pct,
  LAX_FLOAT64(p.blk_p95_us) AS blk_p95_us,
  LAX_INT64(p.blk_ops) AS blk_ops,
  LAX_INT64(p.rss_max_mb) AS rss_max_mb,
  LAX_INT64(p.pulls) AS docker_pulls,
  LAX_INT64(p.pull_ms) AS docker_pull_ms,
  LAX_INT64(p.builds) AS docker_builds,
  LAX_INT64(p.cached) AS buildkit_cached_steps,
  LAX_INT64(p.bk_steps) AS buildkit_steps,
  LAX_FLOAT64(p.gpu_util_pct) AS gpu_util_pct,
  -- The job cgroup of the step (https://jobvm.dev/docs/ebpf, "Cgroup of the job"): the
  -- memory peak of all job processes and the page cache (cg_peak_mb;
  -- cg_peak_src "reset" is exact, "sampled" is a lower bound), the
  -- largest anonymous memory, the OOM kills, the CPU time, the disk bytes
  -- and the PSI stall time of the job cgroup only (not the JobVM
  -- agents). NULL: no cgroup data (an older plugin or image, or the
  -- fallback path of the agent).
  LAX_INT64(p.cg.peak_mb) AS cg_peak_mb,
  JSON_VALUE(p, '$.cg.peak_src') AS cg_peak_src,
  LAX_INT64(p.cg.anon_mb) AS cg_anon_mb,
  LAX_INT64(p.cg.file_mb) AS cg_file_mb,
  LAX_INT64(p.cg.oom_kill) AS cg_oom_kills,
  LAX_INT64(p.cg.refault) AS cg_refault_pages,
  LAX_INT64(p.cg.cpu_ms) AS cg_cpu_ms,
  LAX_INT64(p.cg.rd_b) AS cg_read_bytes,
  LAX_INT64(p.cg.wr_b) AS cg_write_bytes,
  LAX_INT64(p.cg.stall_ms.cpu_some) AS cg_stall_cpu_some_ms,
  LAX_INT64(p.cg.stall_ms.mem_full) AS cg_stall_mem_full_ms,
  LAX_INT64(p.cg.stall_ms.io_full) AS cg_stall_io_full_ms
FROM x
