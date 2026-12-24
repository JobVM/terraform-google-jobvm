# --- Test names in BigQuery (opt-in) and the changed paths of a run ---------
#
# Test names (insights_tests, default false; operator decision 2026-11-26):
# the eBPF plugin writes tests.json to the profiles bucket for each job
# with JUnit XML: the failed tests and the 50 slowest tests (https://jobvm.dev/docs/ebpf
# "Job profile"). With insights_tests = true, the controller (never the
# VM) lists and reads these files once an hour and loads one row for each
# test into the table test_results of the insights dataset: a BigQuery
# load job for each day, WRITE_TRUNCATE of the partition of that day. A
# second load of a day replaces the rows of the day, so no row is there
# two times. The views test_facts, test_slowest, test_flaky and test_trend
# read the table and join job_facts by the profile folder.
#
# Why a load job and not the log sink: the load job is free (BigQuery
# bills the storage only), the rows go to one table with table-level
# access, and the test names never go to Cloud Logging (_Default and the
# insights bucket bill each line twice, and more people can read logs).
# Cost for 1,000 jobs with 250 rows each: about 60 MB of rows, 0.001 USD
# a month of storage; about 2,000 reads of tests.json a day (0.001 USD);
# no query cost until a person reads a view.
#
# Privacy: test names, suites and test file paths can show internal
# product names. A reader of the insights dataset can read them. They stay
# in this project; the events tests.load have counts only.
#
# Permissions with insights_tests = true: the controller service account
# gets roles/storage.objectViewer on the profiles bucket (osv_scan.tf),
# roles/bigquery.jobUser on the project (load jobs) and
# roles/bigquery.dataEditor on the table test_results only.

# insights_tests: the test results of the jobs (opt-in).
variable "insights_tests" {
  description = "Opt-in: once an hour, the controller loads the JUnit test results of each job to the BigQuery table test_results of the insights dataset. Needs insights and ebpf_profiles_bucket. The source is tests.json of the profiles bucket: the failed tests and the 50 slowest tests. Each load is a free load job. Terraform makes the views test_facts, test_slowest, test_flaky and test_trend. The optimizer gets the rules slow_test and flaky_test. Test names can show internal product names, and a reader of the insights dataset can read them. The controller service account gets read access to the profiles bucket and roles/bigquery.jobUser on the project. Its only write access is to the table test_results. false (default): the test names stay only in the profiles bucket."
  type        = bool
  default     = false
}

# insights_run_paths: the changed paths of each run (opt-in).
variable "insights_run_paths" {
  description = "When true, the controller makes one GitHub compare call at the end of each push or pull_request workflow run. The call has low priority under the rate-limit reserve, and the controller caches it for the same commit range. The controller writes the event run.paths: the first two folders of the changed paths with counts, the file extensions and the file kinds. The event never has a full path. The view run_paths of the insights dataset and the optimizer rule path_filter read the event. The GitHub App needs the event workflow_run. A private repository needs the App permission Contents: read. Without it, the event tells why, and the controller makes no more calls for the installation for 1 hour. false: no compare call."
  type        = bool
  default     = true
}

locals {
  insights_tests_on    = var.insights_tests && var.insights && local.ebpf_profiles_on
  insights_tests_table = "${var.project_id}.${local.insights_dataset}.test_results"
  # The controller env of this part (vendor_telemetry.tf).
  insights_tests_env = {
    JOBVM_INSIGHTS_TESTS       = tostring(local.insights_tests_on)
    JOBVM_INSIGHTS_TESTS_TABLE = local.insights_tests_on ? local.insights_tests_table : ""
    JOBVM_INSIGHTS_LOCATION    = local.insights_tests_on ? local.insights_location : ""
    JOBVM_RUN_PATHS            = tostring(var.insights_run_paths)
  }
  # The views of the test rows, in the order of their dependencies.
  insights_tests_views = {
    test_slowest = "the time of each test of each job key in the last 30 days: runs, failures, p50, p95 and the total minutes (insights_tests)"
    test_flaky   = "the tests of the last 30 days that failed and then passed: on a retry in the same job, or on a re-run of the run (insights_tests)"
    test_trend   = "one row for each day, job key and test: runs, failures, flaky results, p50 and p95 (insights_tests)"
  }
}

check "insights_tests_needs" {
  assert {
    condition     = !var.insights_tests || (var.insights && local.ebpf_profiles_on)
    error_message = "insights_tests needs insights = true and ebpf_profiles_bucket = true; the test load is off."
  }
}

resource "google_bigquery_table" "insights_test_results" {
  count               = local.insights_tests_on ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = "test_results"
  description         = "JobVM insights: one row for each failed test and each of the 50 slowest tests of each job (tests.json of the profiles bucket), loaded by the controller once an hour (insights_tests). Test names can show internal product names. Read the view test_facts."
  deletion_protection = false # derived data: the next loads write the days of the bucket again
  schema              = file("${path.module}/insights/test_results.schema.json")
  time_partitioning {
    type          = "DAY"
    field         = "day"
    expiration_ms = var.insights_days * 86400000
  }
  clustering = ["suite", "name"]
  labels     = { jobvm = "insights", jobvm-install = var.name }
}

resource "google_bigquery_table" "insights_test_facts" {
  count               = local.insights_tests_on ? 1 : 0
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = "test_facts"
  description         = "JobVM insights: one row for each test result of a job (test_results with the job columns of job_facts), with the flags retried_in_job and passed_on_rerun (insights_tests)"
  deletion_protection = false
  view {
    query          = templatefile("${path.module}/insights/test_facts.sql", local.insights_vars)
    use_legacy_sql = false
  }
  depends_on = [google_bigquery_table.insights_job_facts, google_bigquery_table.insights_test_results]
}

resource "google_bigquery_table" "insights_tests" {
  for_each            = local.insights_tests_on ? local.insights_tests_views : {}
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.insights[0].dataset_id
  table_id            = each.key
  description         = "JobVM insights: ${each.value}"
  deletion_protection = false
  view {
    query          = templatefile("${path.module}/insights/${each.key}.sql", local.insights_vars)
    use_legacy_sql = false
  }
  depends_on = [google_bigquery_table.insights_test_facts]
}

# The query jobs of the optimizer (optimizer_source.tf) and of insights
# findings (insights_findings.tf) need the same role: one resource for
# all three parts, so a change of one part does not remove the role of
# another part.
resource "google_project_iam_member" "controller_insights_job_user" {
  count   = local.insights_tests_on || local.optimizer_bigquery || local.insights_findings_on ? 1 : 0
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_bigquery_table_iam_member" "controller_test_results_writer" {
  count      = local.insights_tests_on ? 1 : 0
  project    = var.project_id
  dataset_id = google_bigquery_dataset.insights[0].dataset_id
  table_id   = google_bigquery_table.insights_test_results[0].table_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:${google_service_account.controller.email}"
}

output "insights_tests_table" {
  description = "The BigQuery table of the test rows (insights_tests), as project.dataset.table; null when off."
  value       = local.insights_tests_on ? local.insights_tests_table : null
}
