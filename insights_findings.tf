# --- Insights findings from job_facts and step_facts (opt-in) ----------------
#
# When enabled with insights and enable_console, the controller exposes
# GET /console/api/insights/findings (console session or bearer token).
# It reads the BigQuery views job_facts and step_facts (scalar columns
# only; no JSON profile column) and computes ranked findings with
# minutes and USD saved: sizes, cache, flaky jobs, step regressions and
# network problems (https://jobvm.dev/docs/optimize). Reading the views
# scans fewer bytes when insights_tables is true (the default).
#
# Permissions: the controller service account gets roles/bigquery.jobUser
# on the project and roles/bigquery.dataViewer on the insights dataset
# and on its linked log dataset (shared with optimizer_source.tf and
# insights_tests.tf). With insights_real_cost, it also gets
# roles/bigquery.dataViewer on the billing export dataset so it can read
# the job_facts view.

variable "insights_findings" {
  description = "Opt-in. Needs insights and enable_console. Turns on GET /console/api/insights/findings on the controller (console auth). The endpoint reads the BigQuery views job_facts and step_facts (scalar columns only) and returns a ranked list of findings with minutes and USD saved for sizes, cache, flaky jobs, step regressions and network problems (https://jobvm.dev/docs/optimize). Grants the controller service account read access to the insights dataset, its linked log dataset, and (with insights_real_cost) the billing export dataset, plus roles/bigquery.jobUser on the project. Each request bills the BigQuery bytes of the two queries. false (default): off, and no endpoint, env variable or extra grant."
  type        = bool
  default     = false
}

locals {
  insights_findings_on = var.insights_findings && var.insights && var.enable_console
  # The controller env of this part (vendor_telemetry.tf).
  insights_findings_env = local.insights_findings_on ? {
    JOBVM_INSIGHTS_FINDINGS = "true"
  } : {}
}

check "insights_findings_needs" {
  assert {
    condition     = !var.insights_findings || (var.insights && var.enable_console)
    error_message = "insights_findings needs insights = true and enable_console = true; insights findings stay off."
  }
}

# job_facts joins the real cost view when insights_real_cost is true.
# BigQuery checks reader access to that dataset when a caller reads job_facts.
resource "google_bigquery_dataset_iam_member" "controller_insights_billing_reader" {
  count      = local.insights_findings_on && local.insights_real_cost ? 1 : 0
  project    = var.project_id
  dataset_id = google_bigquery_dataset.billing[0].dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = "serviceAccount:${google_service_account.controller.email}"
}
