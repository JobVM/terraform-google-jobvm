-- JobVM insights (https://jobvm.dev/docs/ebpf "Job-end inventory"): one row for each job and action ref
-- that the job used (the folder _work/_actions of the runner). pinned is
-- true when the ref is a full commit SHA; a tag or a branch can move under
-- the workflow (the tj-actions attack of 2025-03 moved tags). The report
-- has the unpinned refs first and at most 30 refs; actions_in_job is the
-- count of all refs of the job. The packages and the images of the job are
-- only in inventory.json.gz of the profiles bucket (profile_url).
SELECT
  f.day,
  f.ended_at,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.head_branch,
  f.actor_kind,
  JSON_VALUE(a, '$.name') AS action,
  JSON_VALUE(a, '$.ref') AS ref,
  CONCAT(JSON_VALUE(a, '$.name'), '@', JSON_VALUE(a, '$.ref')) AS action_ref,
  IFNULL(LAX_BOOL(a.pinned), FALSE) AS pinned,
  SPLIT(JSON_VALUE(a, '$.name'), '/')[SAFE_OFFSET(0)] IN ('actions', 'github') AS github_owned,
  f.actions AS actions_in_job,
  f.profile_url
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.profile, '$.inv.act')) AS a
