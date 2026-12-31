# The views of the billing export (cost_view.tf): the source table, the
# authorized view of another project and the export_partition column.
# An offline plan with mock providers: `tofu test` or `terraform test` in
# terraform/.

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
  billing_export_dataset  = "jobvm_billing"
}

# A table ID in billing_export_dataset: the view reads the export table
# with _PARTITIONTIME. No authorized view.
run "same_dataset" {
  command = plan
  variables {
    billing_export_table = "gcp_billing_export_resource_v1_ABC123"
  }
  assert {
    condition     = strcontains(google_bigquery_table.job_cost[0].view[0].query, "FROM `jobvm-fake-project.jobvm_billing.gcp_billing_export_resource_v1_ABC123`")
    error_message = "job_cost does not read the export table of billing_export_dataset."
  }
  assert {
    condition     = strcontains(google_bigquery_table.job_cost[0].view[0].query, "_PARTITIONTIME AS export_partition")
    error_message = "job_cost does not use _PARTITIONTIME for the export table."
  }
  assert {
    condition     = length(google_bigquery_table.billing_export_rows) == 0 && length(google_bigquery_dataset_access.billing_export_rows) == 0
    error_message = "An authorized view for a table of billing_export_dataset."
  }
  assert {
    condition     = output.billing_export_source == "jobvm-fake-project.jobvm_billing.gcp_billing_export_resource_v1_ABC123"
    error_message = "billing_export_source is wrong."
  }
}

# A full name in another project, direct access: the view reads it.
run "other_project_direct" {
  command = plan
  variables {
    billing_export_table = "admin-project.billing_export.gcp_billing_export_resource_v1_ABC123"
  }
  assert {
    condition     = strcontains(google_bigquery_table.job_cost[0].view[0].query, "FROM `admin-project.billing_export.gcp_billing_export_resource_v1_ABC123`")
    error_message = "job_cost does not read the export table of the other project."
  }
  assert {
    condition     = length(google_bigquery_table.billing_export_rows) == 0 && length(google_bigquery_dataset_access.billing_export_rows) == 0
    error_message = "An authorized view with billing_export_access = direct."
  }
}

# A view as the source: no pseudo-columns, so the day of export_time.
run "source_is_view" {
  command = plan
  variables {
    billing_export_table = "admin-project.billing_export.billing_export_rows"
  }
  assert {
    condition     = strcontains(google_bigquery_table.job_cost[0].view[0].query, "TIMESTAMP_TRUNC(export_time, DAY) AS export_partition") && !strcontains(google_bigquery_table.job_cost[0].view[0].query, "_PARTITIONTIME")
    error_message = "job_cost uses _PARTITIONTIME on a view."
  }
}

# The authorized view: the rows of the install project, an access entry
# on the export dataset, and job_cost reads the rows view.
run "other_project_authorized_view" {
  command = plan
  variables {
    billing_export_table  = "admin-project.billing_export.gcp_billing_export_resource_v1_ABC123"
    billing_export_access = "authorized_view"
  }
  assert {
    condition     = strcontains(google_bigquery_table.billing_export_rows[0].view[0].query, "WHERE project.id = 'jobvm-fake-project'")
    error_message = "The rows view does not filter on the install project."
  }
  assert {
    condition     = strcontains(google_bigquery_table.billing_export_rows[0].view[0].query, "_PARTITIONTIME AS export_partition")
    error_message = "The rows view does not keep the partition of the export table."
  }
  assert {
    condition     = google_bigquery_table.billing_export_rows[0].table_id == "jobvm_billing_export_rows"
    error_message = "The rows view ID is wrong."
  }
  assert {
    condition = (
      google_bigquery_dataset_access.billing_export_rows[0].project == "admin-project" &&
      google_bigquery_dataset_access.billing_export_rows[0].dataset_id == "billing_export" &&
      google_bigquery_dataset_access.billing_export_rows[0].view[0].project_id == "jobvm-fake-project" &&
      google_bigquery_dataset_access.billing_export_rows[0].view[0].dataset_id == "jobvm_billing" &&
      google_bigquery_dataset_access.billing_export_rows[0].view[0].table_id == "jobvm_billing_export_rows"
    )
    error_message = "The access entry on the export dataset is wrong."
  }
  assert {
    condition     = strcontains(google_bigquery_table.job_cost[0].view[0].query, "FROM `jobvm-fake-project.jobvm_billing.jobvm_billing_export_rows`") && strcontains(google_bigquery_table.job_cost[0].view[0].query, "export_partition AS export_partition")
    error_message = "job_cost does not read the rows view."
  }
}

# authorized_view with a table of billing_export_dataset is an error.
run "authorized_view_same_dataset" {
  command = plan
  variables {
    billing_export_table  = "gcp_billing_export_resource_v1_ABC123"
    billing_export_access = "authorized_view"
  }
  expect_failures = [google_bigquery_table.job_cost]
}
