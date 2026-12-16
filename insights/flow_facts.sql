-- JobVM insights (https://jobvm.dev/docs/ebpf "Flow file"): one row for each job and destination of the
-- job profile. A destination is a registrable domain (eTLD+1, for
-- example githubusercontent.com), "(no-dns)", "(private)" or "(other)":
-- the 10 domains of the job with the most bytes. The raw host names are
-- only in the flow file net.jsonl.gz of the profiles bucket (profile_url).
SELECT
  f.day,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.actor_kind,
  JSON_VALUE(d, '$.domain') AS domain,
  LAX_INT64(d.tx) AS tx_bytes,
  LAX_INT64(d.rx) AS rx_bytes,
  LAX_INT64(d.conns) AS connections,
  IFNULL(LAX_INT64(d.failed), 0) AS failed,
  IFNULL(LAX_INT64(d.superseded), 0) AS superseded,
  LAX_INT64(d.ms) AS open_ms,
  f.flow_file_bytes,
  f.profile_url
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.profile, '$.net.top')) AS d
