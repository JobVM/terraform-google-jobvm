-- JobVM insights: one row for each
-- step of a job with the eBPF plugin (the health report, https://jobvm.dev/docs/ebpf).
-- A step is a direct child process of Runner.Worker; its ID is
-- GITHUB_ACTION (for example __run_2 or actions/checkout). PSI values are
-- for the whole VM in the time of the step. The timing fields need the
-- plugin of the insights release; an older plugin gives NULL.
-- $${jf} is the view job_facts, or the rows of job_facts_table of the
-- days that the scheduled query writes (terraform/insights.tf).
--
-- The step ID is not stable: __run_N is the position of the step among
-- the run steps with no id, so a new step moves the IDs of the later
-- steps. When the opt-in insights_step_names setting is true, the
-- controller attaches the display name from the runner worker log on
-- each matching health step ($.name). Otherwise the last columns join
-- the GitHub step (job.steps, gh_steps of job_facts) by the position: the
-- GitHub steps that ran (not skipped, not "Set up job" and not "Complete
-- job") in their order, against the eBPF steps in the order of their
-- start. An equal length does not prove the join: a composite action or
-- a helper process of the runner adds an eBPF step, and a step with no
-- process removes one. So the join applies only when
--   1. both lists have the same length, and the job has all its GitHub
--      steps;
--   2. the step ID of each eBPF step of the job agrees with the GitHub
--      name (id_ok below). One wrong pair removes the join of the job;
--   3. for each step, the GitHub time and the eBPF time agree (5 s or
--      25 %).
-- step_key is "gh:" and 16 hex characters of a SHA-256 of the GitHub
-- step name and its count among the steps with the same name; without
-- the join it is step. The views step_daily and baselines key the steps
-- by step_key.
WITH g AS (
  SELECT
    f.*,
    ARRAY(
      SELECT AS STRUCT
        LAX_INT64(gs.number) AS number,
        JSON_VALUE(gs, '$.name') AS name,
        LAX_INT64(gs.duration_ms) AS duration_ms,
        ROW_NUMBER() OVER (PARTITION BY JSON_VALUE(gs, '$.name') ORDER BY LAX_INT64(gs.number)) AS occurrence
      FROM UNNEST(JSON_QUERY_ARRAY(f.gh_steps)) AS gs
      WHERE IFNULL(JSON_VALUE(gs, '$.conclusion'), '') != 'skipped'
        AND JSON_VALUE(gs, '$.name') NOT IN ('Set up job', 'Complete job')
      ORDER BY LAX_INT64(gs.number)
    ) AS gh_list,
    ARRAY_LENGTH(JSON_QUERY_ARRAY(f.health, '$.steps')) AS ebpf_steps,
    ARRAY_LENGTH(JSON_QUERY_ARRAY(f.gh_steps)) = f.steps_total AS gh_all
  FROM ${jf} f
),
k AS (
  SELECT
    g.*,
    -- id_ok: each step ID of the job agrees with its GitHub name.
    (SELECT LOGICAL_AND(IFNULL(CASE
      -- A repeated ID (the plugin adds #N): the post step or the main step
      -- of the same action, or the job-completed hook (it keeps the ID of
      -- the last step).
      WHEN e.id != e.base THEN
        e.name = 'Complete runner'
        OR e.name = CONCAT('Post ', e.first_name)
        OR (STARTS_WITH(e.first_name, 'Pre ') AND e.name IN (SUBSTR(e.first_name, 5), CONCAT('Post ', SUBSTR(e.first_name, 5))))
      -- A process with no step ID: only a step of the runner has it.
      WHEN REGEXP_CONTAINS(e.id, r'^step-[0-9]+$') THEN
        e.name IN ('Set up runner', 'Initialize containers', 'Stop containers', 'Complete runner')
      -- "Run OWNER/REPO@REF" has the ID __OWNER_REPO, when the step has
      -- no id of its own.
      ELSE e.name NOT IN ('Set up runner', 'Initialize containers', 'Stop containers')
        AND NOT STARTS_WITH(e.name, 'Post Run ')
        AND (NOT STARTS_WITH(e.id, '__')
          OR NOT REGEXP_CONTAINS(e.name, r'^Run [^ /@]+/[^ /@]+(/[^ @]*)?@[^ ]+$')
          OR STARTS_WITH(
            LOWER(REGEXP_REPLACE(e.id, r'[^A-Za-z0-9]', '')),
            LOWER(REGEXP_REPLACE(REGEXP_EXTRACT(e.name, r'^Run ([^/@]+/[^/@]+)'), r'[^A-Za-z0-9]', ''))))
      END, FALSE))
    FROM (
      SELECT
        d.id,
        d.base,
        d.name,
        FIRST_VALUE(d.name) OVER (PARTITION BY d.base ORDER BY d.pos) AS first_name
      FROM (
        SELECT
          pos,
          JSON_VALUE(hs, '$.step') AS id,
          REGEXP_REPLACE(JSON_VALUE(hs, '$.step'), r'#[0-9]+$', '') AS base,
          g.gh_list[SAFE_OFFSET(pos)].name AS name
        FROM UNNEST(JSON_QUERY_ARRAY(g.health, '$.steps')) AS hs WITH OFFSET AS pos
      ) AS d
    ) AS e) AS id_ok
  FROM g
),
x AS (
  SELECT
    f,
    s,
    step_index,
    -- The profile row of the same step ID (the first one).
    (SELECT p FROM UNNEST(JSON_QUERY_ARRAY(f.profile, '$.steps')) AS p
      WHERE JSON_VALUE(p, '$.step') = JSON_VALUE(s, '$.step') LIMIT 1) AS p,
    IF(f.gh_all AND f.id_ok AND ARRAY_LENGTH(f.gh_list) = f.ebpf_steps, f.gh_list[SAFE_OFFSET(step_index)], NULL) AS gh,
    JSON_VALUE(s, '$.name') AS vm_name,
    ROW_NUMBER() OVER (PARTITION BY f.job_id, JSON_VALUE(s, '$.name') ORDER BY step_index) AS vm_occ
  FROM k f,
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
  LAX_INT64(p.cg.stall_ms.io_full) AS cg_stall_io_full_ms,
  -- The GitHub step of the eBPF step (see the top): its number and
  -- name, and the stable key. Prefers the direct VM step name ($.name,
  -- opt-in insights_step_names) over the positional job.steps join.
  IF(gh_ok AND (vm_name IS NULL OR gh.name = vm_name), gh.number, NULL) AS gh_step_number,
  COALESCE(vm_name, IF(gh_ok, gh.name, NULL)) AS gh_step_name,
  CASE
    WHEN vm_name IS NOT NULL THEN CONCAT('gh:', SUBSTR(TO_HEX(SHA256(CONCAT(vm_name, '#', CAST(IF(gh_ok AND gh.name = vm_name, gh.occurrence, vm_occ) AS STRING)))), 1, 16))
    WHEN gh_ok THEN CONCAT('gh:', SUBSTR(TO_HEX(SHA256(CONCAT(gh.name, '#', CAST(gh.occurrence AS STRING)))), 1, 16))
    ELSE JSON_VALUE(s, '$.step')
  END AS step_key
FROM x,
  -- gh_ok: the join applies, and the GitHub time and the eBPF time agree.
  UNNEST([gh.name IS NOT NULL AND (LAX_INT64(s.wall_ms) IS NULL OR gh.duration_ms IS NULL
    OR ABS(LAX_INT64(s.wall_ms) - gh.duration_ms) <= GREATEST(5000, 0.25 * gh.duration_ms))]) AS gh_ok
