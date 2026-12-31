# The data source of the optimizer rules (optimizer_source.tf): the
# controller env and the BigQuery read roles of the controller. An
# offline plan with mock providers.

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
}

run "optimizer_source_default_no_console" {
  command = plan

  assert {
    condition     = local.optimizer_source_env["JOBVM_OPTIMIZER_SOURCE"] == "auto"
    error_message = "The default is auto."
  }
  assert {
    condition     = length(google_bigquery_dataset_iam_member.controller_insights_reader) == 0 && length(google_project_iam_member.controller_insights_job_user) == 0
    error_message = "No console: no optimizer, so no BigQuery role for the controller."
  }
}

run "optimizer_source_auto_console" {
  command = plan

  variables {
    enable_console = true
  }

  assert {
    condition     = length(google_bigquery_dataset_iam_member.controller_insights_reader) == 1 && google_bigquery_dataset_iam_member.controller_insights_reader[0].role == "roles/bigquery.dataViewer"
    error_message = "auto with the insights tables: the controller reads the insights dataset."
  }
  assert {
    condition     = length(google_bigquery_dataset_iam_member.controller_insights_logs_reader) == 1 && google_bigquery_dataset_iam_member.controller_insights_logs_reader[0].role == "roles/bigquery.dataViewer"
    error_message = "The view events reads the linked dataset: the controller reads it."
  }
  assert {
    condition     = length(google_project_iam_member.controller_insights_job_user) == 1 && google_project_iam_member.controller_insights_job_user[0].role == "roles/bigquery.jobUser"
    error_message = "The controller runs query jobs."
  }
  assert {
    condition     = local.vendortel_env["JOBVM_OPTIMIZER_SOURCE"] == "auto"
    error_message = "The source goes to the controller env."
  }
}

run "optimizer_source_logging" {
  command = plan

  variables {
    enable_console   = true
    optimizer_source = "logging"
  }

  assert {
    condition     = length(google_bigquery_dataset_iam_member.controller_insights_reader) == 0 && length(google_bigquery_dataset_iam_member.controller_insights_logs_reader) == 0 && length(google_project_iam_member.controller_insights_job_user) == 0
    error_message = "logging: no BigQuery role for the controller."
  }
}

run "optimizer_source_no_tables" {
  command = plan

  variables {
    enable_console  = true
    insights_tables = false
  }

  assert {
    condition     = length(google_bigquery_dataset_iam_member.controller_insights_reader) == 0 && length(google_project_iam_member.controller_insights_job_user) == 0
    error_message = "No daily tables: auto reads Cloud Logging, and the controller gets no BigQuery role."
  }
}

run "optimizer_source_bad" {
  command = plan

  variables {
    optimizer_source = "bq"
  }

  expect_failures = [var.optimizer_source]
}
