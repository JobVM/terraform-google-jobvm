# The rendered SQL of the insights views (insights.tf, insights_tests.tf)
# is the SQL that the SQL checker of the JobVM controller reads.
# The test compares the SHA-256 of each view query of the plan with
# tests/testdata/insights_sql.json. The SQL checker writes that file. An
# offline plan with mock providers.
#
# A change of a view SQL file or of the render in insights.tf needs a new
# testdata file from the SQL checker. A change of the render also needs
# the same change in the render of the SQL checker.

mock_provider "google-beta" {}

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      name   = "projects/jobvm-fake-project/serviceAccounts/jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      email  = "jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      member = "serviceAccount:jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    }
  }
  mock_data "google_project" {
    defaults = {
      number = "123456789012"
    }
  }
}

mock_provider "random" {}
mock_provider "time" {}

mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code = 404
    }
  }
}

mock_provider "http" {
  alias = "published"
  mock_data "http" {
    defaults = {
      status_code = 200
    }
  }
}

variables {
  project_id     = "jobvm-fake-project"
  allowed_owners = ["octo-org"]
  # A module release has a digest (scripts/module-release.sh).
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
  # The Go render uses these values (TestInsightsTerraformRender).
  insights_tests       = true
  ebpf_profiles_bucket = true
  insights_tables      = true
}

run "insights_render_matches_go" {
  command = plan

  assert {
    condition = (
      sha256(google_bigquery_table.insights_events[0].view[0].query) == jsondecode(file("${path.module}/tests/testdata/insights_sql.json"))["events"] &&
      sha256(google_bigquery_table.insights_cost_lines[0].view[0].query) == jsondecode(file("${path.module}/tests/testdata/insights_sql.json"))["cost_lines"] &&
      sha256(google_bigquery_table.insights_job_facts[0].view[0].query) == jsondecode(file("${path.module}/tests/testdata/insights_sql.json"))["job_facts"] &&
      sha256(google_bigquery_table.insights_test_facts[0].view[0].query) == jsondecode(file("${path.module}/tests/testdata/insights_sql.json"))["test_facts"]
    )
    error_message = "The query of events, cost_lines, job_facts or test_facts is not the Go render. Run the Go test with -update (see the top of this file)."
  }
  assert {
    condition = alltrue(flatten([
      for set in [google_bigquery_table.insights_detail, google_bigquery_table.insights_rollup, google_bigquery_table.insights_rule, google_bigquery_table.insights_tests] : [
        for k, r in set : sha256(r.view[0].query) == lookup(jsondecode(file("${path.module}/tests/testdata/insights_sql.json")), k, "")
      ]
    ]))
    error_message = "The query of a detail, rollup, rule or test view is not the Go render. Run the Go test with -update (see the top of this file)."
  }
  assert {
    condition     = sha256(google_bigquery_data_transfer_config.insights[0].params["query"]) == jsondecode(file("${path.module}/tests/testdata/insights_sql.json"))["materialize"]
    error_message = "The script of the scheduled query is not the Go render. Run the Go test with -update (see the top of this file)."
  }
  assert {
    condition = length(keys(jsondecode(file("${path.module}/tests/testdata/insights_sql.json")))) == (
      4 + 1 + length(google_bigquery_table.insights_detail) + length(google_bigquery_table.insights_rollup) +
      length(google_bigquery_table.insights_rule) + length(google_bigquery_table.insights_tests)
    )
    error_message = "The Go render has another number of views than Terraform."
  }
}
