-- JobVM insights: DNS, TCP and
-- bytes of each job for each host group (eBPF plugin). A host group is a
-- host of the fixed list (https://jobvm.dev/docs/telemetry "The fixed host list") or one
-- of the buckets private-address, cloud-provider-api and other-public.
-- No raw host name is stored.
SELECT
  f.day,
  f.ended_at,
  f.job_id,
  f.repo,
  f.workflow,
  f.job_name,
  f.region,
  JSON_VALUE(g, '$.host') AS host_group,
  LAX_INT64(g.dns.n) AS dns_lookups,
  LAX_INT64(g.dns.fail) AS dns_failures,
  LAX_INT64(g.dns.timeout) AS dns_timeouts,
  LAX_FLOAT64(g.dns.p95_ms) AS dns_p95_ms,
  LAX_INT64(g.tcp.n) AS tcp_connections,
  LAX_INT64(g.tcp.fail) AS tcp_failures,
  LAX_INT64(g.tcp.resets) AS tcp_resets,
  LAX_INT64(g.tcp.retrans) AS tcp_retrans,
  LAX_INT64(g.tcp.segs) AS tcp_segs,
  LAX_FLOAT64(g.tcp.connect_p95_ms) AS tcp_connect_p95_ms,
  LAX_INT64(g.tx) AS tx_bytes,
  LAX_INT64(g.rx) AS rx_bytes
FROM `${dataset}.job_facts` f,
  UNNEST(JSON_QUERY_ARRAY(f.health, '$.groups')) AS g
