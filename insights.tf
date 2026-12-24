# --- Insights data: job facts in BigQuery ---------------------------------------
#
# The data foundation of the insights (https://jobvm.dev/docs/observability).
# The controller writes one JSON log line for each decision (https://jobvm.dev/docs/events)
# and one cost line for each VM (https://jobvm.dev/docs/cost-reporting). A log sink copies
# these lines to a log bucket of this install with Log Analytics. The
# bucket has a linked BigQuery dataset. Views in the dataset <name>_insights
# turn the lines into job facts, step facts, process facts and daily
# rollups. No new server.
#
# Cost at scale:
# a view over the log lines reads all lines of the retention for each
# query. With insights_tables (default on) a scheduled query writes
# job_facts and step_facts once a day to tables with one partition for
# each UTC day, clustered by repository and workflow. It writes only the
# new days and the last 3 days. The views job_facts and step_facts read
# the tables, plus the lines of the last days that are not in the tables
# yet. The other views read job_facts or step_facts.
#
# Why a log bucket and not a BigQuery sink (events.tf): a BigQuery sink
# makes the table columns from the first lines, so a later line with
# another type in the same field is lost, and the table exists only after
# the first line. Log Analytics keeps the payload as one JSON column, so a
# view can exist at apply time and reads each field with JSON functions.
#
# Data and privacy: the lines stay in this project. They hold the
# repository, workflow and job names, the commit, the branch, the actor
# login and the labels of each job. They never hold a secret, a raw
# outbound host name (host groups only, https://jobvm.dev/docs/telemetry) or a command
# line (a hash only). The vendor telemetry reads none of this.
#
# Permissions: a sink to a log bucket of the same project needs no grant.
# A reader needs roles/bigquery.dataViewer on <name>_insights and on the
# linked dataset, and roles/bigquery.jobUser on the project. The scheduled
# query runs as the service account <name>-insights: it reads the linked
# dataset (and the billing export view), and writes <name>_insights only.

variable "insights" {
  description = "The insights data (https://jobvm.dev/docs/observability). A log sink copies the JobVM event lines and cost lines of the install to a log bucket <name>-insights with Log Analytics. Terraform makes BigQuery views in the dataset <name>_insights (\"-\" becomes \"_\"). The views are job_facts, step_facts, process_facts, tool_facts, host_facts, profile_facts, flow_facts, action_facts, package_facts, run_facts, rerun_facts, daily_rollup, step_daily, coverage_daily, decision_ledger, monthly_cost, baselines, regressions, spot_history, advice_outcome, nat_facts, run_paths and spot_savings. The data stays in this project. The cost is about 0.01 USD for each 1,000 jobs. false: no bucket, no sink and no views."
  type        = bool
  default     = true
}

variable "insights_days" {
  description = "The retention of the insights log bucket in days (insights). The views can read jobs of this period. Cloud Logging bills the storage after 30 days."
  type        = number
  default     = 400
  validation {
    condition     = var.insights_days >= 1 && var.insights_days <= 3650 && floor(var.insights_days) == var.insights_days
    error_message = "insights_days must be a whole number from 1 to 3650."
  }
}

variable "insights_tables" {
  description = "With insights, a scheduled query writes job_facts and step_facts once a day to the tables job_facts_table and step_facts_table. The query uses the BigQuery Data Transfer Service and the service account <name>-insights. Each table has a partition for each UTC day. BigQuery clusters each table by repository and workflow. The views then read the tables. A query then reads only the days that it selects, not all log lines of the retention. false: the views read the log lines for each query."
  type        = bool
  default     = true
}

variable "insights_refresh_days" {
  description = "With insights_tables, the scheduled query writes the last N days of job_facts_table and step_facts_table again on each daily run: event lines and billing export rows that come late. A run reads the log lines of N + 2 days. More days cost more BigQuery bytes for each run; fewer days keep fewer late rows. At most insights_days - 3."
  type        = number
  default     = 3
  validation {
    condition     = var.insights_refresh_days >= 1 && var.insights_refresh_days <= 60 && floor(var.insights_refresh_days) == var.insights_refresh_days
    error_message = "insights_refresh_days must be a whole number from 1 to 60."
  }
}

variable "insights_refresh_long_days" {
  description = "With insights_tables and the real cost join (insights_real_cost), the run of the scheduled query on Monday (UTC) writes the last N days again, not insights_refresh_days: the billing export changes the cost of a day for some days, and the credits and corrections of a month come up to some days after the month end. Cost: that run reads the log lines and the billing export of N + 2 days, once a week (35: about 7 times the bytes of a daily run, so about twice the bytes of the scheduled query in a week). 0: no long refresh. Without the real cost join it has no effect. At most insights_days - 3."
  type        = number
  default     = 35
  validation {
    condition     = var.insights_refresh_long_days >= 0 && var.insights_refresh_long_days <= 400 && floor(var.insights_refresh_long_days) == var.insights_refresh_long_days
    error_message = "insights_refresh_long_days must be a whole number from 0 to 400."
  }
}

variable "insights_location" {
  description = "The location of the insights log bucket and of its BigQuery datasets (insights), for example us-central1 or us. Empty: the region of the install. To join the real cost of the billing export (billing_export_table), use the location of that dataset (billing_export_location): BigQuery joins only in one location."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^([a-z0-9-]+)?$", lower(var.insights_location)))
    error_message = "insights_location must be a location such as us-central1, us or eu."
  }
}

locals {
  insights_location = lower(var.insights_location != "" ? var.insights_location : var.region)
  insights_dataset  = replace("${var.name}_insights", "-", "_")
  insights_link     = replace("${var.name}_insights_logs", "-", "_")
  # The real cost per job joins only in the location of the billing export.
  insights_real_cost = var.insights && local.job_cost_view_on && lower(var.billing_export_location) == local.insights_location
  # The JobVM lines of this install: the decision events (https://jobvm.dev/docs/events)
  # and the cost lines (https://jobvm.dev/docs/cost-reporting). The cleanup
  # and janitor tasks write the cost lines: on the controller service, or
  # on the tasks service with tasks_service = true.
  insights_filter = join(" ", [
    "resource.type=\"cloud_run_revision\"${local.event_origin_and} AND (",
    "(jsonPayload.jobvm_event>=1 AND jsonPayload.install=\"${var.name}\")",
    "OR (resource.labels.service_name=(\"${var.name}-controller\" OR \"${var.name}-tasks\") AND jsonPayload.message=\"cost: job estimate\"))",
  ])
  insights_tables = var.insights && var.insights_tables
  insights_vars = {
    logs      = "${var.project_id}.${local.insights_link}._AllLogs"
    dataset   = "${var.project_id}.${local.insights_dataset}"
    install   = var.name
    job_cost  = local.insights_real_cost ? local.job_cost_view : ""
    cost_days = var.insights_days
    # job_facts.sql: the window of the log lines and the days of the jobs.
    # These values read all lines of the retention.
    ts_from  = "TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL ${var.insights_days} DAY)"
    ts_to    = "TIMESTAMP_ADD(CURRENT_TIMESTAMP(), INTERVAL 1 DAY)"
    day_from = "DATE '1970-01-01'"
    day_to   = "DATE '9999-12-31'"
    # step_facts.sql: the job facts that it reads.
    jf = "`${var.project_id}.${local.insights_dataset}.job_facts`"
  }
  insights_table = {
    job_facts  = "${var.project_id}.${local.insights_dataset}.job_facts_table"
    step_facts = "${var.project_id}.${local.insights_dataset}.step_facts_table"
  }
  # The days that the scheduled query writes again on each run (lines and
  # billing export rows that come late), and on Monday with the real cost
  # join (insights_refresh_long_days). A refresh needs the log lines of
  # its days plus 2 days in the retention. The views read the log lines of
  # the last 3 days for the jobs after the last day in the tables: today,
  # yesterday until the run at 04:00 UTC, and 1 day of lines before them.
  insights_refresh_days      = max(1, min(var.insights_refresh_days, var.insights_days - 3))
  insights_refresh_long_days = local.insights_real_cost ? max(0, min(var.insights_refresh_long_days, var.insights_days - 3)) : 0
  insights_live_days         = 3
  # The job facts of the days after the tables, from the log lines.
  insights_job_facts_live = templatefile("${path.module}/insights/job_facts.sql", merge(local.insights_vars, {
    ts_from  = "TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL ${local.insights_live_days} DAY)"
    day_from = "(SELECT IFNULL(DATE_ADD(MAX(day), INTERVAL 1 DAY), DATE_SUB(CURRENT_DATE(), INTERVAL ${local.insights_live_days - 1} DAY)) FROM `${local.insights_table.job_facts}`)"
  }))
  insights_job_facts_sql = local.insights_tables ? join("\n", [
    "-- JobVM insights: job_facts_table (written once a day by the scheduled",
    "-- query ${var.name}-insights-tables), plus the jobs of the days after the",
    "-- table from the log lines (terraform/insights/job_facts.sql).",
    "-- An older release wrote the time in the queue of a job with no runner",
    "-- as job_ms.",
    "SELECT * REPLACE (",
    "  IF(timeline IN ('no_runner', 'skipped'), NULL, job_ms) AS job_ms,",
    "  IF(timeline IN ('no_runner', 'skipped'), NULL, queue_to_start_ms) AS queue_to_start_ms)",
    "FROM `${local.insights_table.job_facts}`",
    "UNION ALL",
    "SELECT * FROM (",
    local.insights_job_facts_live,
    ")",
  ]) : templatefile("${path.module}/insights/job_facts.sql", local.insights_vars)
  insights_step_facts_sql = local.insights_tables ? join("\n", [
    "-- JobVM insights: step_facts_table (written once a day by the scheduled",
    "-- query ${var.name}-insights-tables), plus the steps of the jobs of the",
    "-- days after the table (terraform/insights/step_facts.sql).",
    "SELECT * FROM `${local.insights_table.step_facts}`",
    "UNION ALL",
    "SELECT * FROM (",
    templatefile("${path.module}/insights/step_facts.sql", merge(local.insights_vars, {
      jf = "(\n${local.insights_job_facts_live}\n)"
    })),
    ")",
  ]) : templatefile("${path.module}/insights/step_facts.sql", local.insights_vars)
  # The script of the scheduled query. BigQuery prunes the log partitions
  # with the script variables day_from and day_to.
  insights_materialize_sql = templatefile("${path.module}/insights/materialize.sql", {
    dataset      = "${var.project_id}.${local.insights_dataset}"
    days         = var.insights_days
    refresh_days = local.insights_refresh_days
    long_days    = local.insights_refresh_long_days
    job_facts_query = templatefile("${path.module}/insights/job_facts.sql", merge(local.insights_vars, {
      ts_from  = "TIMESTAMP_SUB(TIMESTAMP(day_from), INTERVAL 2 DAY)"
      ts_to    = "TIMESTAMP_ADD(TIMESTAMP(DATE_ADD(day_to, INTERVAL 1 DAY)), INTERVAL 6 HOUR)"
      day_from = "day_from"
      day_to   = "day_to"
    }))
    step_facts_query = templatefile("${path.module}/insights/step_facts.sql", merge(local.insights_vars, {
      jf = "(SELECT * FROM `${local.insights_table.job_facts}` WHERE day BETWEEN day_from AND day_to)"
    }))
  })
  # The views in the order of their dependencies: a view reads only the
  # views of an earlier stage. The stage selects the resource of the view:
  # base (one resource for each view), detail (reads job_facts), rollup
  # (reads job_facts, step_facts, events or a detail view) or rule (reads a
  # rollup view). The resources select the views by the stage, not by the
  # position in this list.
  insights_views = [
    { id = "events", stage = "base", what = "one row for each JobVM event line of the install" },
    { id = "cost_lines", stage = "base", what = "one row for each cost estimate line (one for each runner VM)" },
    { id = "job_facts", stage = "base", what = "one row for each job: run context, timeline, usage, pressure, failure class, cost, cache and the carbon estimate (energy_wh, co2e_g)" },
    { id = "step_facts", stage = "detail", what = "one row for each step of a job with the eBPF plugin: timing, CPU, pressure, DNS, TCP, bytes and the job profile of the step" },
    { id = "process_facts", stage = "detail", what = "the processes with the most CPU time of each job (hashed arguments only); no rows for a job without the eBPF plugin or with a health report that lost the list (8 KiB limit)" },
    { id = "tool_facts", stage = "detail", what = "the CPU time of each tool (go, npm, docker, apt, ...) of each job; no rows for a job without the eBPF plugin or with a health report that lost the list (8 KiB limit)" },
    { id = "host_facts", stage = "detail", what = "DNS, TCP and bytes of each job for each host group (fixed host list or bucket)" },
    { id = "profile_facts", stage = "detail", what = "the functions with the most on-CPU and off-CPU time of each job and step (job profile)" },
    { id = "flow_facts", stage = "detail", what = "the 10 destinations (registrable domains) of each job with the most bytes: bytes, connections, failed and superseded connects, open time (from the flow file of the job)" },
    { id = "action_facts", stage = "detail", what = "one row for each job and action ref (owner/repo@ref) of the job-end inventory, with the flag pinned (a full commit SHA)" },
    { id = "build_facts", stage = "detail", what = "one row for each job, build tool and one of its 10 slowest units (target, package, task or Dockerfile step): the unit time and cache result, the totals and the cache hit rate of the tool (from the build records of the job profile)" },
    { id = "cache_use_facts", stage = "detail", what = "one row for each job, actions/cache restore and one of its 5 largest top folders (a label: fixed folder names, other names as *): the restored bytes and files, the folders with a file, the folders that the job read after the restore, and the largest child folder (from the cache content use of the job profile)" },
    { id = "package_facts", stage = "detail", what = "the package install time of each package manager in each step (job profile)" },
    { id = "run_facts", stage = "detail", what = "one row for each attempt of a workflow run: the run record (run.state: trigger, pull requests, run time, superseded) and the sums of its JobVM jobs" },
    { id = "rerun_facts", stage = "detail", what = "one row for each job attempt that did not pass and that a later attempt of the run re-ran: flaky, the re-run wait, the failed step, the error signature and the failure signature" },
    { id = "daily_rollup", stage = "rollup", what = "one row for each day, repository, workflow and job name (with the sums of the carbon estimate)" },
    { id = "step_daily", stage = "rollup", what = "one row for each day, repository, workflow, job name and step" },
    { id = "coverage_daily", stage = "rollup", what = "the data coverage of each day: jobs with a completed webhook against the jobs with a timeline, use, health, cost, real cost, steps and profile record (doctor check gcp.insights-coverage)" },
    { id = "decision_ledger", stage = "rollup", what = "one row for each day, decision event and reason of the automatic decisions (cpu_auto, disk, optimize, hedge, failover, prestart, advice, spot flip, brake): the jobs, the cost, and the OOM kills and failures of those jobs" },
    { id = "monthly_cost", stage = "rollup", what = "one row for each month, repository and workflow: the estimated and real cost, the GitHub-hosted price and the saving, and the cost of failed, cancelled and flaky jobs and of unused VMs, and the sums of the carbon estimate (energy_wh, co2e_g)" },
    { id = "spot_history", stage = "rollup", what = "one row for each day, zone and machine type of the daily spot history of Google (spot.history: the 30-day preemption rate and the spot price), with the spot jobs and preemptions of the install in the same zone and type" },
    { id = "advice_outcome", stage = "rollup", what = "one row for each machine family, zone, capacity advice score bucket and zone rank of the spot first options of the last 30 days (launch.start details.advice): the launches, the insert results (success, first choice, quota, stockout, other, none) and their shares" },
    { id = "nat_facts", stage = "rollup", what = "one row for each day, region and Cloud NAT gateway (project.nat, free Cloud Monitoring metrics read each hour): the packets dropped for lack of NAT ports, the failed allocations, the largest port use, and the jobs with drops and how many of them did not pass (job.project_records)" },
    { id = "baselines", stage = "rollup", what = "the baseline of each job key, step, machine type and metric (job time, queue time, cost, cache restore time, step time): the median and the MAD of the 14 days before the last 3 days, and of the last 3 days, with the suspect values of each side (also the CPU platform mix)" },
    { id = "run_paths", stage = "rollup", what = "one row for each attempt of a completed push or pull_request run with the changed paths of its commit range (run.paths: path prefixes of two folders, counts, file extensions and kinds, docs_only) and the JobVM jobs of the attempt" },
    { id = "spot_savings", stage = "rollup", what = "one row for each month, repository and workflow: the spot saving against the on-demand price (on_demand_usd of the cost lines), the estimate of the preempted spot jobs, the net saving, and the minutes and cost of the re-runs of the preempted jobs" },
    { id = "regressions", stage = "rule", what = "the baselines with a regression in the last 3 days, with the impact for 30 days and the suspects (image, runner, agent, controller, region, cpu_platform, setting, cache, outside_host)" },
  ]
  insights_view_what = { for v in local.insights_views : v.id => v.what }
  insights_stage_views = {
    for stage in ["detail", "rollup", "rule"] : stage => { for v in local.insights_views : v.id => v.what if v.stage == stage }
  }
}

resource "google_logging_project_bucket_config" "insights" {
  count            = var.insights ? 1 : 0
  project          = var.project_id
  location         = local.insights_location
  bucket_id        = "${var.name}-insights"
  retention_days   = var.insights_days
  enable_analytics = true
  description      = "JobVM insights: the event and cost lines of the install ${var.name}"
  depends_on       = [google_project_service.apis]
}

resource "google_logging_linked_dataset" "insights" {
  count       = var.insights ? 1 : 0
  link_id     = local.insights_link
  bucket      = google_logging_project_bucket_config.insights[0].id
  description = "JobVM insights: the linked dataset of the log bucket ${var.name}-insights"
}

resource "google_logging_project_sink" "insights" {
  count       = var.insights ? 1 : 0
  project     = var.project_id
  name        = "${var.name}-insights"
  description = "JobVM insights: the event and cost lines of the install ${var.name}"
  destination = "logging.googleapis.com/${google_logging_project_bucket_config.insights[0].id}"
  filter      = local.insights_filter
  # The _Default bucket keeps its copy: jobvm events, jobvm cost and the
  # console read it as before.
  unique_writer_identity = true
  # First the controller that writes the origin value, then this filter.
  depends_on = [google_cloud_run_v2_service.run]
}

resource "google_bigquery_dataset" "insights" {
  count                      = var.insights ? 1 : 0
  project                    = var.project_id
  dataset_id                 = local.insights_dataset
  location                   = local.insights_location
  description                = "JobVM insights views of the install ${var.name}. The data is in the linked dataset ${local.insights_link}."
  delete_contents_on_destroy = true # views only; the data is in the log bucket
  labels                     = { jobvm = "insights", jobvm-install = var.name }
  depends_on                 = [google_project_service.apis]
}

# One resource for each view, so that a view can depend on the views
# before it (BigQuery checks the query of a view when it makes the view).
resource "google_bigquery_table" "insights_events" {
  count               = var.insights ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = "events"
  description         = "JobVM insights: ${local.insights_view_what["events"]}"
  deletion_protection = false
  view {
    query          = templatefile("${path.module}/insights/events.sql", local.insights_vars)
    use_legacy_sql = false
  }
  depends_on = [google_logging_linked_dataset.insights]
}

resource "google_bigquery_table" "insights_cost_lines" {
  count               = var.insights ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = "cost_lines"
  description         = "JobVM insights: ${local.insights_view_what["cost_lines"]}"
  deletion_protection = false
  view {
    query          = templatefile("${path.module}/insights/cost_lines.sql", local.insights_vars)
    use_legacy_sql = false
  }
  depends_on = [google_logging_linked_dataset.insights]
}

resource "google_bigquery_table" "insights_job_facts" {
  count               = var.insights ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = "job_facts"
  description         = "JobVM insights: ${local.insights_view_what["job_facts"]}"
  deletion_protection = false
  view {
    query          = local.insights_job_facts_sql
    use_legacy_sql = false
  }
  depends_on = [google_bigquery_table.insights_events, google_bigquery_table.insights_cost_lines, google_bigquery_table.job_cost, google_bigquery_table.insights_tables]
}

resource "google_bigquery_table" "insights_detail" {
  for_each            = var.insights ? local.insights_stage_views["detail"] : {}
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = each.key
  description         = "JobVM insights: ${each.value}"
  deletion_protection = false
  view {
    query          = each.key == "step_facts" ? local.insights_step_facts_sql : templatefile("${path.module}/insights/${each.key}.sql", local.insights_vars)
    use_legacy_sql = false
  }
  depends_on = [google_bigquery_table.insights_job_facts]
}

resource "google_bigquery_table" "insights_rollup" {
  for_each            = var.insights ? local.insights_stage_views["rollup"] : {}
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = each.key
  description         = "JobVM insights: ${each.value}"
  deletion_protection = false
  view {
    query          = templatefile("${path.module}/insights/${each.key}.sql", local.insights_vars)
    use_legacy_sql = false
  }
  depends_on = [google_bigquery_table.insights_job_facts, google_bigquery_table.insights_detail]
}

resource "google_bigquery_table" "insights_rule" {
  for_each            = var.insights ? local.insights_stage_views["rule"] : {}
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = each.key
  description         = "JobVM insights: ${each.value}"
  deletion_protection = false
  view {
    query          = templatefile("${path.module}/insights/${each.key}.sql", local.insights_vars)
    use_legacy_sql = false
  }
  depends_on = [google_bigquery_table.insights_rollup]
}

# --- Tables of job_facts and step_facts (insights_tables) --------------------

# The tables have the columns of the queries job_facts.sql and
# step_facts.sql, in the same order (the views read SELECT * of the table
# UNION ALL the query). After a change of the columns of a query, write
# the schema again: terraform/insights/schema.sh.
# A change of a column type replaces the table; the next run of the
# scheduled query then writes all days of the retention again.
resource "google_bigquery_table" "insights_tables" {
  for_each = local.insights_tables ? {
    job_facts_table  = { schema = "job_facts.schema.json", cluster = ["repo", "workflow", "job_name"], what = "job_facts" }
    step_facts_table = { schema = "step_facts.schema.json", cluster = ["repo", "workflow", "job_name", "step"], what = "step_facts" }
  } : {}
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = each.key
  description         = "JobVM insights: the rows of ${each.value.what} of each day, written once a day by the scheduled query ${var.name}-insights-tables. Read the view ${each.value.what}: it adds the days that are not in this table yet."
  deletion_protection = false # derived data: the scheduled query writes it again from the log lines
  schema              = file("${path.module}/insights/${each.value.schema}")
  time_partitioning {
    type          = "DAY"
    field         = "day"
    expiration_ms = var.insights_days * 86400000
  }
  clustering = each.value.cluster
  labels     = { jobvm = "insights", jobvm-install = var.name }
}

# The identity of the scheduled query. It reads the log lines (the linked
# dataset) and the billing export view, and writes the insights dataset.
resource "google_service_account" "insights" {
  count        = local.insights_tables ? 1 : 0
  project      = var.project_id
  account_id   = "${var.name}-insights"
  display_name = "JobVM insights scheduled query"
}

resource "google_project_iam_member" "insights_job_user" {
  count   = local.insights_tables ? 1 : 0
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = google_service_account.insights[0].member
}

resource "google_bigquery_dataset_iam_member" "insights_writer" {
  count      = local.insights_tables ? 1 : 0
  project    = var.project_id
  dataset_id = google_bigquery_dataset.insights[0].dataset_id
  role       = "roles/bigquery.dataEditor"
  member     = google_service_account.insights[0].member
}

resource "google_bigquery_dataset_iam_member" "insights_logs_reader" {
  count      = local.insights_tables ? 1 : 0
  project    = var.project_id
  dataset_id = google_logging_linked_dataset.insights[0].link_id
  role       = "roles/bigquery.dataViewer"
  member     = google_service_account.insights[0].member
}

resource "google_bigquery_dataset_iam_member" "insights_billing_reader" {
  count      = local.insights_tables && local.insights_real_cost ? 1 : 0
  project    = var.project_id
  dataset_id = google_bigquery_dataset.billing[0].dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = google_service_account.insights[0].member
}

# The service agent of the BigQuery Data Transfer Service. Google makes
# it only at the first use of the service, so in a new project it does
# not exist yet, and the role below fails with "does not exist". This
# resource makes it (google-beta only; no change in a project that has
# it).
resource "google_project_service_identity" "dts" {
  count      = local.insights_tables ? 1 : 0
  provider   = google-beta
  project    = var.project_id
  service    = "bigquerydatatransfer.googleapis.com"
  depends_on = [google_project_service.apis]
}

# The BigQuery Data Transfer Service gets a token of the service account
# for each run.
resource "google_service_account_iam_member" "insights_dts" {
  count              = local.insights_tables ? 1 : 0
  service_account_id = google_service_account.insights[0].name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-bigquerydatatransfer.iam.gserviceaccount.com"
  # The literal name (not the email of the identity) keeps the plan of an
  # existing install free of a replacement.
  depends_on = [google_project_service_identity.dts]
}

# Once a day at 04:00 UTC: the lines of a job that ended before midnight
# are in the bucket then. The first run writes all days of the retention
# (the backfill). To run it at once after the first apply: BigQuery >
# Scheduled queries > <name>-insights-tables > Run transfer now.
resource "google_bigquery_data_transfer_config" "insights" {
  count                = local.insights_tables ? 1 : 0
  project              = var.project_id
  location             = local.insights_location
  display_name         = "${var.name}-insights-tables"
  data_source_id       = "scheduled_query"
  schedule             = "every day 04:00"
  service_account_name = google_service_account.insights[0].email
  params = {
    query = local.insights_materialize_sql
  }
  depends_on = [
    google_bigquery_table.insights_tables,
    google_bigquery_table.insights_events,
    google_bigquery_table.insights_cost_lines,
    google_project_iam_member.insights_job_user,
    google_bigquery_dataset_iam_member.insights_writer,
    google_bigquery_dataset_iam_member.insights_logs_reader,
    google_bigquery_dataset_iam_member.insights_billing_reader,
    google_service_account_iam_member.insights_dts,
  ]
}

output "insights_dataset" {
  description = "The BigQuery dataset with the insights views (insights), as project.dataset; null when off."
  value       = var.insights ? "${var.project_id}.${local.insights_dataset}" : null
}

output "insights_real_cost" {
  description = "true when job_facts joins the real cost of the billing export (billing_export_table set and insights_location = billing_export_location)."
  value       = local.insights_real_cost
}

output "insights_tables" {
  description = "The tables that the scheduled query <name>-insights-tables writes once a day (insights_tables), as project.dataset.table; empty when off."
  value       = local.insights_tables ? [for k in sort(keys(google_bigquery_table.insights_tables)) : "${var.project_id}.${local.insights_dataset}.${k}"] : []
}
