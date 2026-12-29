-- JobVM insights (https://jobvm.dev/docs/ebpf "Cache content use"): one row for each job, actions/cache
-- restore and top folder of the job profile. A top folder is one of the
-- 5 largest folders of the archive. The folder is a label: the fixed
-- folder names stay, each other name is "*" ("~" is the home of the
-- runner, "ws" the workspace). used_dirs counts the folders with a file
-- that the job read after the restore and before the next save. The
-- restore columns repeat on each row of the restore. The paths of all
-- folders are in cache_use.json.gz of the profiles bucket (profile_url).
SELECT
  f.day,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.conclusion,
  e_pos + 1 AS restore_rank,
  IFNULL(LAX_INT64(e.ms), 0) AS restore_ms,
  IFNULL(LAX_INT64(e.archive_bytes), 0) AS archive_bytes,
  IFNULL(LAX_INT64(e.bytes), 0) AS restore_bytes,
  IFNULL(LAX_INT64(e.files), 0) AS restore_files,
  LAX_FLOAT64(e.pct) AS restore_used_pct,
  IFNULL(LAX_BOOL(e.saved), FALSE) AS saved,
  IFNULL(LAX_INT64(e.exit), 0) AS tar_exit,
  r_pos + 1 AS folder_rank,
  JSON_VALUE(r, '$.label') AS folder,
  LAX_INT64(r.bytes) AS folder_bytes,
  LAX_INT64(r.files) AS folder_files,
  LAX_INT64(r.dirs) AS folder_dirs,
  LAX_INT64(r.used) AS used_dirs,
  LAX_FLOAT64(r.pct) AS used_pct,
  JSON_VALUE(r, '$.kids[0].label') AS top_child,
  LAX_INT64(r.kids[0].bytes) AS top_child_bytes,
  LAX_INT64(r.kids[0].used) AS top_child_used_dirs,
  f.cache_use_capped AS capped,
  f.profile_url
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.profile, '$.cache_use.ent')) AS e WITH OFFSET AS e_pos
  LEFT JOIN UNNEST(JSON_QUERY_ARRAY(e, '$.roots')) AS r WITH OFFSET AS r_pos
