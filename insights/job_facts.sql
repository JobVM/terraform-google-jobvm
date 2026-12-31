-- JobVM insights: one row for each
-- job that ended (the event job.timeline). The row joins the run context,
-- the start timeline, the CPU and memory use (job.usage), the pressure and
-- network health (eBPF), the failure class (job.failure), the launch
-- events, the cost estimate of the VM that ran the job, the cache
-- operations of the VM and, when the billing export is in the same
-- location, the real cost of that VM.
--
-- Terraform renders this file three times (terraform/insights.tf):
--   - the scheduled query writes the days of the table job_facts_table,
--   - the view job_facts reads the days after the table from the lines,
--   - with insights_tables = false, the view job_facts reads all lines.
-- $${ts_from} and $${ts_to} limit the log lines that the query reads (the
-- linked dataset is partitioned by timestamp). $${day_from} and $${day_to}
-- select the jobs by the UTC day of the job.timeline line. The window
-- starts 2 days before the first day: a job has lines (the queued webhook,
-- the launch events) before its end.
WITH
e AS (
  SELECT * FROM `${dataset}.events`
  WHERE job_id IS NOT NULL AND job_id > 0
    AND timestamp >= ${ts_from} AND timestamp < ${ts_to}
),
j AS (
  SELECT
    job_id,
    ARRAY_AGG(IF(event = 'job.timeline', STRUCT(timestamp, day, reason, details, run_id, repo, workflow, job_name,
      vm, zone, machine_type, spot, duration_ms), NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS tl,
    ARRAY_AGG(IF(event = 'job.usage', details, NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS us,
    ARRAY_AGG(IF(event = 'job.failure', STRUCT(reason, details), NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS fl,
    ARRAY_AGG(IF(event = 'job.steps', details, NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS st,
    ARRAY_AGG(IF(event = 'launch.done', reason, NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS runtime,
    ARRAY_AGG(IF(event = 'launch.optimize', reason, NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS optimize,
    ARRAY_AGG(IF(event = 'launch.cpu_auto', reason, NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS cpu_auto,
    ARRAY_AGG(IF(event = 'launch.disk', JSON_VALUE(details, '$.disk'), NULL) IGNORE NULLS ORDER BY timestamp DESC LIMIT 1)[SAFE_OFFSET(0)] AS disk,
    MIN(IF(event = 'webhook.received' AND reason = 'queued', timestamp, NULL)) AS queued_at,
    COUNTIF(event = 'launch.start') AS launches,
    COUNTIF(event = 'launch.fail') AS launch_failures,
    COUNTIF(event = 'launch.fallback') AS launch_fallbacks,
    COUNTIF(event = 'launch.skip') AS launch_skips,
    COUNTIF(event = 'launch.hedge') AS launch_hedges,
    COUNTIF(event = 'vm.preempted') AS preemptions,
    COUNTIF(event = 'job.relaunch') AS relaunches,
    COUNTIF(event = 'runner.swap') AS runner_swaps
  FROM e
  GROUP BY job_id
),
-- The cost lines of the window, one for each VM life: a second delete of
-- the same VM (the cleanup and the janitor) writes a second line with
-- the same created_at.
cl AS (
  SELECT * FROM `${dataset}.cost_lines`
  WHERE vm IS NOT NULL
    AND timestamp >= ${ts_from} AND timestamp < ${ts_to}
  QUALIFY IFNULL(ABS(TIMESTAMP_DIFF(created_at, LAG(created_at) OVER (PARTITION BY vm ORDER BY timestamp), SECOND)), 999) > 10
),
-- The job that ran on the VM of each cost line. GitHub gives a runner to
-- any queued job with the same labels, so this is often not the job that
-- the VM was launched for (job_id of the line; 366 of 559 jobs on a
-- test install, 2026-11-26). The VM must exist at the end of the job and
-- be deleted after the job start. A warm pool VM with more than one job
-- gives its line to the nearest job. A relaunch can make a second VM
-- with the same name: the job keeps the VM that was created last.
m AS (
  SELECT * FROM (
    SELECT
      cl.vm,
      cl.timestamp,
      cl.created_at,
      jt.job_id AS ran_job_id,
      cl.est_usd,
      cl.vm_seconds,
      SAFE_DIVIDE(cl.github_usd, cl.github_minutes) AS github_usd_per_min,
      cl.on_demand_usd
    FROM cl
    JOIN (
      SELECT job_id, tl.vm AS vm, tl.timestamp AS ended_at,
        IFNULL(LAX_INT64(tl.details.phases_ms.job), 0) + IFNULL(LAX_INT64(tl.details.phases_ms.vm_delete), 0) AS ms
      FROM j WHERE tl.vm IS NOT NULL
    ) jt
      ON cl.vm = jt.vm
      AND cl.created_at <= jt.ended_at
      AND cl.timestamp >= TIMESTAMP_SUB(jt.ended_at, INTERVAL jt.ms + 600000 MILLISECOND)
    QUALIFY ROW_NUMBER() OVER (PARTITION BY cl.vm, cl.timestamp ORDER BY ABS(TIMESTAMP_DIFF(cl.timestamp, jt.ended_at, MILLISECOND))) = 1
  )
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ran_job_id ORDER BY created_at DESC) = 1
),
c AS (
  SELECT ran_job_id AS job_id, SUM(est_usd) AS est_usd, SUM(vm_seconds) AS vm_seconds,
    MAX(github_usd_per_min) AS github_usd_per_min, COUNT(*) AS vms,
    -- NULL when a VM of the job has no on-demand estimate.
    IF(COUNTIF(on_demand_usd IS NULL) > 0, NULL, SUM(on_demand_usd)) AS on_demand_usd
  FROM m
  GROUP BY 1
),
-- VMs that ran no job (a hedge VM that lost, a VM of a job that another
-- runner took): the cost goes to the job that the VM was launched for.
u AS (
  SELECT cl.job_id, SUM(cl.est_usd) AS unused_vm_usd, COUNT(*) AS unused_vms
  FROM cl
  LEFT JOIN m USING (vm, timestamp)
  WHERE m.vm IS NULL AND cl.job_id IS NOT NULL
  GROUP BY 1
),
%{ if job_cost != "" ~}
-- The real cost of each VM: the export row of a VM or of its disk has
-- the resource name of the VM. The label jobvm-job is the job that the VM
-- was launched for, like job_id of a cost line, so the join uses the
-- name. Free trial and other credits make the net cost 0; real_gross_usd
-- is the cost before the credits.
rc AS (
  SELECT resource AS vm, SUM(net_cost_usd) AS real_cost_usd, SUM(gross_cost_usd) AS real_gross_usd
  FROM `${job_cost}`
  WHERE resource != ''
    AND export_partition >= TIMESTAMP_SUB(${ts_from}, INTERVAL 1 DAY)
  GROUP BY 1
),
%{ endif ~}
f AS (
  SELECT
    j.job_id,
    j.tl.timestamp AS ended_at,
    j.tl.day AS day,
    j.tl.run_id AS run_id,
    j.tl.repo AS repo,
    SPLIT(j.tl.repo, '/')[SAFE_OFFSET(0)] AS owner,
    j.tl.workflow AS workflow,
    j.tl.job_name AS job_name,
    JSON_VALUE(j.tl.details, '$.conclusion') AS conclusion,
    j.tl.reason AS timeline,
    j.fl.reason AS failure_class,
    LAX_BOOL(j.fl.details.infra) AS infra_failure,
    LAX_INT64(j.tl.details.run_attempt) AS run_attempt,
    JSON_VALUE(j.tl.details, '$.head_sha') AS head_sha,
    JSON_VALUE(j.tl.details, '$.head_branch') AS head_branch,
    JSON_VALUE(j.tl.details, '$.actor') AS actor,
    JSON_VALUE(j.tl.details, '$.labels') AS labels,
    JSON_VALUE(j.tl.details, '$.health.run.event') AS github_event,
    LAX_INT64(j.tl.details.health.run.pr) AS pr,
    j.tl.vm AS vm,
    j.tl.zone AS zone,
    REGEXP_EXTRACT(j.tl.zone, r'^(.+)-[a-z]$') AS region,
    j.tl.machine_type AS machine_type,
    SPLIT(j.tl.machine_type, '-')[SAFE_OFFSET(0)] AS family,
    j.tl.spot AS spot,
    j.runtime,
    j.optimize,
    j.cpu_auto,
    j.disk,
    j.queued_at,
    -- The start timeline (https://jobvm.dev/docs/start-time), ms.
    LAX_INT64(j.tl.details.phases_ms.github_webhook) AS github_webhook_ms,
    LAX_INT64(j.tl.details.phases_ms.queue_task) AS queue_task_ms,
    -- The wait before the launch of a new runner, when another job took
    -- the first runner of the job. github_webhook_ms is then NULL.
    LAX_INT64(j.tl.details.phases_ms.runner_swap) AS runner_swap_ms,
    LAX_INT64(j.tl.details.phases_ms.vm_insert) AS vm_insert_ms,
    LAX_INT64(j.tl.details.phases_ms.vm_provision) AS vm_provision_ms,
    LAX_INT64(j.tl.details.phases_ms.guest_boot) AS guest_boot_ms,
    LAX_INT64(j.tl.details.phases_ms.runner_register) AS runner_register_ms,
    LAX_INT64(j.tl.details.phases_ms.github_assign) AS github_assign_ms,
    -- A job with no runner did not run. A controller of 1.2.1 or older
    -- wrote its time in the queue as the phase job.
    IF(j.tl.reason IN ('no_runner', 'skipped'), NULL, LAX_INT64(j.tl.details.phases_ms.job)) AS job_ms,
    LAX_INT64(j.tl.details.phases_ms.vm_delete) AS vm_delete_ms,
    IF(j.tl.reason IN ('no_runner', 'skipped'), NULL, j.tl.duration_ms) AS queue_to_start_ms, -- GitHub created_at to started_at
    JSON_VALUE(j.tl.details, '$.missing') AS missing_phases,
    -- CPU and memory use.
    LAX_INT64(j.us.vcpus) AS vcpus,
    LAX_INT64(j.us.cpu_p50_pm) AS cpu_p50_pm,
    LAX_INT64(j.us.cpu_p95_pm) AS cpu_p95_pm,
    LAX_INT64(j.us.cpu_max_pm) AS cpu_max_pm,
    LAX_INT64(j.us.mem_p95_mb) AS mem_p95_mb,
    LAX_INT64(j.us.mem_max_mb) AS mem_max_mb,
    LAX_INT64(j.us.mem_total_mb) AS mem_total_mb,
    LAX_INT64(j.us.req_cpu) AS req_cpu,
    LAX_FLOAT64(j.us.req_ram_gb) AS req_ram_gb,
    -- Pressure and network health of the job (https://jobvm.dev/docs/ebpf).
    LAX_FLOAT64(j.us.psi_cpu_some_p95) AS psi_cpu_some_p95,
    LAX_FLOAT64(j.us.psi_mem_some_p95) AS psi_mem_some_p95,
    LAX_FLOAT64(j.us.psi_mem_full_p95) AS psi_mem_full_p95,
    LAX_FLOAT64(j.us.psi_io_some_p95) AS psi_io_some_p95,
    LAX_FLOAT64(j.us.psi_io_full_p95) AS psi_io_full_p95,
    LAX_FLOAT64(j.us.disk_await_p95_ms) AS disk_await_p95_ms,
    LAX_FLOAT64(j.us.dns_lookups) AS dns_lookups,
    LAX_FLOAT64(j.us.dns_p95_ms) AS dns_p95_ms,
    LAX_FLOAT64(j.us.dns_fail_pct) AS dns_fail_pct,
    LAX_FLOAT64(j.us.tcp_connections) AS tcp_connections,
    LAX_FLOAT64(j.us.tcp_connect_p95_ms) AS tcp_connect_p95_ms,
    LAX_FLOAT64(j.us.tcp_fail_pct) AS tcp_fail_pct,
    LAX_FLOAT64(j.us.tcp_retrans_pct) AS tcp_retrans_pct,
    -- Guest facts of a failed job (https://jobvm.dev/docs/start-time "Failure classes").
    LAX_INT64(j.fl.details.oom_kills) AS oom_kills,
    -- vm_full, limit (a memory limit inside the job, for example of a
    -- container), likely_limit or unknown. NULL: an older controller.
    JSON_VALUE(j.fl.details, '$.oom_cause') AS oom_cause,
    LAX_INT64(j.fl.details.enospc) AS enospc,
    LAX_INT64(j.fl.details.disk_free_mb) AS disk_free_mb,
    -- Launch events.
    j.launches, j.launch_failures, j.launch_fallbacks, j.launch_skips, j.launch_hedges,
    j.preemptions, j.relaunches, j.runner_swaps,
    -- Cost of the VM that ran the job (https://jobvm.dev/docs/cost-reporting).
    c.est_usd,
    c.vm_seconds,
    -- The GitHub-hosted price of the job minutes, with the price for
    -- each minute of the same runner size.
    c.github_usd_per_min * CEIL(LAX_INT64(j.tl.details.phases_ms.job) / 60000) AS github_usd,
    c.vms,
    -- VMs that were launched for this job and ran no job.
    IFNULL(u.unused_vms, 0) AS unused_vms,
    IFNULL(u.unused_vm_usd, 0) AS unused_vm_usd,
%{ if job_cost != "" ~}
    rc.real_cost_usd,
    rc.real_gross_usd,
%{ else ~}
    CAST(NULL AS FLOAT64) AS real_cost_usd,
    CAST(NULL AS FLOAT64) AS real_gross_usd,
%{ endif ~}
    -- The job profile of the eBPF plugin (https://jobvm.dev/docs/ebpf, "Job profile").
    LAX_INT64(j.tl.details.profile.cpu.ms) AS cpu_profile_ms,
    LAX_INT64(j.tl.details.profile.offcpu.ms) AS offcpu_ms,
    LAX_FLOAT64(j.tl.details.profile.sched.runq_p95_us) AS runq_p95_us,
    LAX_FLOAT64(j.tl.details.profile.sched.steal_pct) AS steal_pct,
    LAX_INT64(j.tl.details.profile.tests.tests) AS tests,
    LAX_INT64(j.tl.details.profile.tests.failures) AS test_failures,
    LAX_INT64(j.tl.details.profile.tests.errors) AS test_errors,
    LAX_INT64(j.tl.details.profile.tests.skipped) AS test_skipped,
    LAX_INT64(j.tl.details.profile.tests.time_ms) AS test_time_ms,
    LAX_INT64(j.tl.details.profile.docker.pulls) AS docker_pulls,
    LAX_INT64(j.tl.details.profile.docker.pull_ms) AS docker_pull_ms,
    LAX_INT64(j.tl.details.profile.docker.builds) AS docker_builds,
    LAX_INT64(j.tl.details.profile.docker.cached) AS buildkit_cached_steps,
    LAX_INT64(j.tl.details.profile.docker.steps) AS buildkit_steps,
    LAX_FLOAT64(j.tl.details.profile.gpu.util_p95_pct) AS gpu_util_p95_pct,
    LAX_INT64(j.tl.details.profile.gpu.mem_max_mb) AS gpu_mem_max_mb,
    LAX_INT64(j.tl.details.profile.exec.execs) AS execs,
    LAX_INT64(j.tl.details.profile.exec.peak_rss_mb) AS peak_rss_mb,
    -- The gs:// folder of the per-job files (pprof, exec trace, tests).
    JSON_VALUE(j.tl.details, '$.profile.url') AS profile_url,
    -- The step facts of the eBPF plugin; step_facts and the other views
    -- read them.
    j.tl.details.health AS health,
    j.tl.details.profile AS profile,
    -- The columns after the cache columns (the order of the table:
    -- terraform/insights/job_facts.schema.json). The software of the job
    -- and the default branch, and the first failed GitHub step of
    -- job.steps.
    JSON_VALUE(j.tl.details, '$.default_branch') AS default_branch,
    JSON_VALUE(j.tl.details, '$.controller_version') AS controller_version,
    JSON_VALUE(j.tl.details, '$.agent_version') AS agent_version,
    -- Without runner_version_read, the field has the setting of the
    -- controller (1.4.0 and older), not the runner of the job.
    IF(JSON_VALUE(j.tl.details, '$.runner_version_read') = 'true', JSON_VALUE(j.tl.details, '$.runner_version'), NULL) AS runner_version,
    IFNULL(LAX_BOOL(j.tl.details.runner_version_read), FALSE) AS runner_version_read,
    JSON_VALUE(j.tl.details, '$.image') AS image,
    JSON_VALUE(j.tl.details, '$.image_name') AS image_name,
    LAX_INT64(j.st.steps_total) AS steps_total,
    (SELECT JSON_VALUE(s, '$.name') FROM UNNEST(JSON_QUERY_ARRAY(j.st, '$.steps')) AS s
      WHERE JSON_VALUE(s, '$.conclusion') IN ('failure', 'timed_out')
      ORDER BY LAX_INT64(s.number) LIMIT 1) AS failed_step,
    -- The machine of the job: the CPU platform
    -- and the physical host of the VM (GCE), and the CPU model that the
    -- guest saw. The view baselines reads cpu_platform (the suspect
    -- cpu_platform of the view regressions).
    JSON_VALUE(j.tl.details, '$.cpu_platform') AS cpu_platform,
    JSON_VALUE(j.tl.details, '$.cpu_model') AS cpu_model,
    JSON_VALUE(j.tl.details, '$.physical_host') AS physical_host,
    -- The kind of the sender (person, bot or coding_agent) and the
    -- name of a coding agent (the controller finds them from the GitHub
    -- sender). The actor stays a hash.
    JSON_VALUE(j.tl.details, '$.actor_kind') AS actor_kind,
    JSON_VALUE(j.tl.details, '$.coding_agent') AS coding_agent,
    -- The flow file of the job (net.jsonl.gz in the profiles bucket):
    -- its size (gzip and JSON bytes) and its connections. The view
    -- flow_facts has the 10 domains with the most bytes.
    LAX_INT64(j.tl.details.profile.net.file_bytes) AS flow_file_bytes,
    LAX_INT64(j.tl.details.profile.net.raw_bytes) AS flow_raw_bytes,
    LAX_INT64(j.tl.details.profile.net.flows) AS flows,
    LAX_INT64(j.tl.details.profile.net.domains) AS flow_domains,
    -- The off-CPU time in fsync and fdatasync (an estimate from 2 %
    -- of the context switches), and the unsafe I/O setting of the job.
    LAX_INT64(j.tl.details.profile.offcpu.waits.fsync) AS fsync_ms,
    IFNULL(LAX_BOOL(j.tl.details.unsafe_io), FALSE) AS unsafe_io,
    -- The job-end inventory (https://jobvm.dev/docs/ebpf "Job-end inventory"). The
    -- size of inventory.json.gz in the profiles bucket (gzip and JSON
    -- bytes), the time of the walks and if the time budget cut a walk;
    -- the root file system; the folder sizes in bytes (a cut walk gives a
    -- lower bound); the actions and the unpinned actions (the view
    -- action_facts has the refs); the packages by ecosystem; the pulled
    -- Docker images. NULL: the job has no inventory part.
    LAX_INT64(j.tl.details.profile.inv.file_bytes) AS inv_file_bytes,
    LAX_INT64(j.tl.details.profile.inv.raw_bytes) AS inv_raw_bytes,
    LAX_INT64(j.tl.details.profile.inv.dur_ms) AS inv_ms,
    -- inv_scan_cut: the size scan of a folder stopped at its 3 s budget
    -- (sizes_cut names the folders; their sizes are lower bounds). It is
    -- not a cut of inventory.json.gz (files_cut, inventory_cut). Older
    -- events have the key cut.
    IF(j.tl.details.profile.inv IS NULL, NULL, COALESCE(LAX_BOOL(j.tl.details.profile.inv.scan_cut), LAX_BOOL(j.tl.details.profile.inv.cut), FALSE)) AS inv_scan_cut,
    LAX_INT64(j.tl.details.profile.inv.disk_bytes) AS disk_bytes,
    LAX_INT64(j.tl.details.profile.inv.disk_used) AS disk_used_bytes,
    LAX_INT64(j.tl.details.profile.inv.sizes.workspace) AS size_workspace_bytes,
    LAX_INT64(j.tl.details.profile.inv.sizes.work) AS size_work_bytes,
    IF(j.tl.details.profile.inv IS NULL, NULL, IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.home_cache), 0) + IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.npm), 0) + IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.go_mod), 0) + IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.gradle), 0) + IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.m2), 0) + IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.cargo), 0)) AS size_caches_bytes,
    LAX_INT64(j.tl.details.profile.inv.sizes.toolcache) AS size_toolcache_bytes,
    LAX_INT64(j.tl.details.profile.inv.sizes.tmp) AS size_tmp_bytes,
    IF(j.tl.details.profile.inv IS NULL, NULL, IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.docker_images), 0) + IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.docker_volumes), 0) + IFNULL(LAX_INT64(j.tl.details.profile.inv.sizes.docker_build_cache), 0)) AS size_docker_bytes,
    LAX_INT64(j.tl.details.profile.inv.actions) AS actions,
    LAX_INT64(j.tl.details.profile.inv.unpinned) AS unpinned_actions,
    LAX_INT64(j.tl.details.profile.inv.pkgs) AS packages,
    (SELECT LAX_INT64(e.pkgs) FROM UNNEST(JSON_QUERY_ARRAY(j.tl.details.profile.inv.eco)) AS e WHERE JSON_VALUE(e.eco) = 'deb') AS packages_deb,
    (SELECT LAX_INT64(e.pkgs) FROM UNNEST(JSON_QUERY_ARRAY(j.tl.details.profile.inv.eco)) AS e WHERE JSON_VALUE(e.eco) = 'npm') AS packages_npm,
    (SELECT LAX_INT64(e.pkgs) FROM UNNEST(JSON_QUERY_ARRAY(j.tl.details.profile.inv.eco)) AS e WHERE JSON_VALUE(e.eco) = 'pypi') AS packages_pypi,
    (SELECT LAX_INT64(e.pkgs) FROM UNNEST(JSON_QUERY_ARRAY(j.tl.details.profile.inv.eco)) AS e WHERE JSON_VALUE(e.eco) = 'go') AS packages_go,
    (SELECT LAX_INT64(e.pkgs) FROM UNNEST(JSON_QUERY_ARRAY(j.tl.details.profile.inv.eco)) AS e WHERE JSON_VALUE(e.eco) = 'maven') AS packages_maven,
    (SELECT LAX_INT64(e.pkgs) FROM UNNEST(JSON_QUERY_ARRAY(j.tl.details.profile.inv.eco)) AS e WHERE JSON_VALUE(e.eco) = 'cargo') AS packages_cargo,
    LAX_INT64(j.tl.details.profile.inv.images) AS docker_images_pulled,
    -- The build records of the job profile (part build): the count of
    -- the tool rows and the switches that the agent turned on. The view
    -- build_facts has the rows and the slowest units.
    ARRAY_LENGTH(JSON_QUERY_ARRAY(j.tl.details.profile.build.tools)) AS build_tools,
    ARRAY_TO_STRING(JSON_VALUE_ARRAY(j.tl.details.profile.build.switches), ',') AS build_switches,
    -- The cache content use of the job profile (part cache-use,
    -- https://jobvm.dev/docs/ebpf "Cache content use"): the actions/cache restores, the
    -- restored bytes, the restore time, the share of the restored folders
    -- that the job read after the restore (percent), the bytes of the
    -- top folders with no read, and capped (the folder map of the plugin
    -- was full: the share can be too low). The view cache_use_facts has
    -- the folders. NULL: the job has no cache use part or no restore.
    LAX_INT64(j.tl.details.profile.cache_use.restores) AS cache_use_restores,
    LAX_INT64(j.tl.details.profile.cache_use.bytes) AS cache_use_bytes,
    LAX_INT64(j.tl.details.profile.cache_use.ms) AS cache_use_ms,
    LAX_FLOAT64(j.tl.details.profile.cache_use.used_pct) AS cache_used_pct,
    LAX_INT64(j.tl.details.profile.cache_use.dead_bytes) AS cache_dead_bytes,
    IF(j.tl.details.profile.cache_use IS NULL, NULL, IFNULL(LAX_BOOL(j.tl.details.profile.cache_use.capped), FALSE)) AS cache_use_capped,
    -- The label smt=off (full cores, https://jobvm.dev/docs/cost "Full
    -- cores"): 1 thread per core, and the vCPU count of the machine type
    -- that GCE bills (the guest sees half of it; vcpus has the guest
    -- count). NULL: the default of the type.
    LAX_INT64(j.tl.details.threads_per_core) AS threads_per_core,
    LAX_INT64(j.tl.details.vcpu_billed) AS vcpu_billed,
    -- The carbon estimate of the job (details.carbon, the controller
    -- computes it; https://jobvm.dev/docs/optimize "Carbon estimate"). An estimate
    -- from a power model, not a measurement: the energy with the PUE
    -- (Wh), the location-based CO2e (g), the grid intensity of the region
    -- (g CO2e/kWh) and the carbon-free energy share of Google in the
    -- region (percent, a fact of the region). NULL: no estimate.
    LAX_FLOAT64(j.tl.details.carbon.wh) AS energy_wh,
    LAX_FLOAT64(j.tl.details.carbon.co2e_g) AS co2e_g,
    LAX_FLOAT64(j.tl.details.carbon.grid_g_kwh) AS grid_g_kwh,
    LAX_FLOAT64(j.tl.details.carbon.cfe_pct) AS cfe_pct,
    -- The error signature of a failed job (https://jobvm.dev/docs/events "Error
    -- signature"): 16 hex characters of a SHA-256 of the normalized first
    -- error line of the failed step, the shape of that line (only the
    -- words of a fixed list; no names, no values), and the count of
    -- "##[error]" lines. NULL: no error line, or an
    -- agent without error signatures.
    JSON_VALUE(j.tl.details, '$.error_sig') AS error_sig,
    JSON_VALUE(j.tl.details, '$.error_shape') AS error_shape,
    LAX_INT64(j.tl.details.error_lines) AS error_lines,
    -- The estimate of the VMs of the job at the on-demand price (the cost
    -- line, https://jobvm.dev/docs/cost-reporting): est_usd for an
    -- on-demand VM. NULL: a spot VM of an older controller.
    c.on_demand_usd,
    -- The wait of the queued job by its cause, ms (details.wait_ms_by_reason
    -- of job.timeline, https://jobvm.dev/docs/events). NULL: no hold.
    j.tl.details.wait_ms_by_reason AS wait_ms_by_reason,
    -- The GitHub steps of the job (details.steps of job.steps: number,
    -- name, status, conclusion, started_at, completed_at, duration_ms).
    -- step_facts joins them to the eBPF steps.
    JSON_QUERY(j.st, '$.steps') AS gh_steps,
    -- The label form of the workflow name (lowercase, [a-z0-9_-], 63
    -- characters at most): the join key with cost_lines.workflow_key.
    SUBSTR(REGEXP_REPLACE(LOWER(j.tl.workflow), r'[^a-z0-9_-]', '_'), 1, 63) AS workflow_key
  FROM j
  LEFT JOIN c USING (job_id)
  LEFT JOIN u USING (job_id)
%{ if job_cost != "" ~}
  LEFT JOIN rc ON rc.vm = j.tl.vm
%{ endif ~}
  WHERE j.tl IS NOT NULL
    AND j.tl.day BETWEEN ${day_from} AND ${day_to}
),
-- Cache operations of the VM in the time of the job.
-- A warm pool VM can serve more than one job, so the join uses the time.
k AS (
  SELECT
    f.job_id,
    COUNTIF(o.reason IN ('restore_hit', 'restore_miss')) AS cache_lookups,
    COUNTIF(o.reason = 'restore_hit') AS cache_hits,
    COUNTIF(o.reason = 'restore_hit' AND LAX_BOOL(o.details.exact)) AS cache_exact_hits,
    COUNTIF(o.reason = 'restore_miss') AS cache_misses,
    COUNTIF(o.reason = 'save') AS cache_saves,
    COUNTIF(o.reason IN ('denied', 'error', 'save_conflict')) AS cache_errors,
    SUM(IF(o.reason = 'restored', LAX_INT64(o.details.bytes), 0)) AS cache_restored_bytes,
    SUM(IF(o.reason = 'restored', LAX_INT64(o.details.ms), 0)) AS cache_restore_ms,
    SUM(IF(o.reason = 'uploaded', LAX_INT64(o.details.bytes), 0)) AS cache_uploaded_bytes,
    SUM(IF(o.reason = 'uploaded', LAX_INT64(o.details.ms), 0)) AS cache_upload_ms
  FROM f
  JOIN `${dataset}.events` o
    ON o.event = 'cache.op' AND o.vm = f.vm
    AND o.timestamp >= ${ts_from} AND o.timestamp < ${ts_to}
    AND o.timestamp BETWEEN TIMESTAMP_SUB(f.ended_at, INTERVAL IFNULL(f.job_ms, 0) + IFNULL(f.vm_delete_ms, 0) + 600000 MILLISECOND) AND f.ended_at
  GROUP BY f.job_id
)
SELECT
  f.* EXCEPT (default_branch, controller_version, agent_version, runner_version, image, image_name, steps_total, failed_step,
    cpu_platform, cpu_model, physical_host, actor_kind, coding_agent, flow_file_bytes, flow_raw_bytes, flows,
    flow_domains, fsync_ms, unsafe_io, inv_file_bytes, inv_raw_bytes, inv_ms, inv_scan_cut, disk_bytes, disk_used_bytes,
    size_workspace_bytes, size_work_bytes, size_caches_bytes, size_toolcache_bytes, size_tmp_bytes, size_docker_bytes,
    actions, unpinned_actions, packages, packages_deb, packages_npm, packages_pypi, packages_go, packages_maven,
    packages_cargo, docker_images_pulled, build_tools, build_switches, energy_wh, co2e_g, grid_g_kwh, cfe_pct, error_sig, error_shape, error_lines,
    cache_use_restores, cache_use_bytes, cache_use_ms, cache_used_pct, cache_dead_bytes, cache_use_capped,
    threads_per_core, vcpu_billed, on_demand_usd, wait_ms_by_reason, gh_steps, workflow_key, runner_swap_ms, oom_cause,
    runner_version_read),
  IFNULL(k.cache_lookups, 0) AS cache_lookups,
  IFNULL(k.cache_hits, 0) AS cache_hits,
  IFNULL(k.cache_exact_hits, 0) AS cache_exact_hits,
  IFNULL(k.cache_misses, 0) AS cache_misses,
  IFNULL(k.cache_saves, 0) AS cache_saves,
  IFNULL(k.cache_errors, 0) AS cache_errors,
  IFNULL(k.cache_restored_bytes, 0) AS cache_restored_bytes,
  IFNULL(k.cache_restore_ms, 0) AS cache_restore_ms,
  IFNULL(k.cache_uploaded_bytes, 0) AS cache_uploaded_bytes,
  IFNULL(k.cache_upload_ms, 0) AS cache_upload_ms,
  f.default_branch,
  f.controller_version,
  f.agent_version,
  f.runner_version,
  f.image,
  f.image_name,
  f.steps_total,
  f.failed_step,
  -- The failure signature of a failed job: 16 hex characters of a
  -- SHA-256 of the failure class and of the error signature (the
  -- normalized first error line of the failed step, "e:" and error_sig).
  -- A job with no error signature (no error line, or an agent without
  -- error signatures) uses the name of the first failed step in its
  -- place. Jobs of one job key with the same signature failed for the
  -- same class with the same error, or in the same step.
  IF(f.conclusion IN ('failure', 'timed_out'),
    SUBSTR(TO_HEX(SHA256(CONCAT(IFNULL(f.failure_class, ''), '|',
      IF(f.error_sig IS NOT NULL, CONCAT('e:', f.error_sig), IFNULL(f.failed_step, ''))))), 1, 16),
    NULL) AS failure_sig,
  -- The machine facts are the last columns: a new column goes to the end
  -- of the table (job_facts.schema.json).
  f.cpu_platform,
  f.cpu_model,
  f.physical_host,
  f.actor_kind,
  f.coding_agent,
  f.flow_file_bytes,
  f.flow_raw_bytes,
  f.flows,
  f.flow_domains,
  f.fsync_ms,
  f.unsafe_io,
  f.inv_file_bytes,
  f.inv_raw_bytes,
  f.inv_ms,
  f.inv_scan_cut,
  f.disk_bytes,
  f.disk_used_bytes,
  f.size_workspace_bytes,
  f.size_work_bytes,
  f.size_caches_bytes,
  f.size_toolcache_bytes,
  f.size_tmp_bytes,
  f.size_docker_bytes,
  f.actions,
  f.unpinned_actions,
  f.packages,
  f.packages_deb,
  f.packages_npm,
  f.packages_pypi,
  f.packages_go,
  f.packages_maven,
  f.packages_cargo,
  f.docker_images_pulled,
  f.build_tools,
  f.build_switches,
  f.energy_wh,
  f.co2e_g,
  f.grid_g_kwh,
  f.cfe_pct,
  f.error_sig,
  f.error_shape,
  f.error_lines,
  f.cache_use_restores,
  f.cache_use_bytes,
  f.cache_use_ms,
  f.cache_used_pct,
  f.cache_dead_bytes,
  f.cache_use_capped,
  f.threads_per_core,
  f.vcpu_billed,
  f.on_demand_usd,
  f.wait_ms_by_reason,
  f.gh_steps,
  f.workflow_key,
  f.runner_swap_ms,
  f.oom_cause,
  f.runner_version_read
FROM f
LEFT JOIN k USING (job_id)
