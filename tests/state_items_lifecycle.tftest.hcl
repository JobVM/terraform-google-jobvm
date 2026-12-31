# The lifecycle rules of the item keys of the controller state
# (state/items/, provider.ItemState: the job end claims and the pending
# records), of the re-run records (state/rerun/) and the max-parallel
# slot records (state/maxpar/), and of the usage meter claims
# (state/claims/).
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
}

run "item_keys_expire" {
  command = plan

  assert {
    condition     = length(google_storage_bucket.artifacts.lifecycle_rule) == 3
    error_message = "The artifacts bucket has three lifecycle rules: the item keys, the re-run records and the usage claims."
  }
  assert {
    condition     = one(google_storage_bucket.artifacts.lifecycle_rule[0].condition).age == 3
    error_message = "GCS deletes an item key 3 days after its last write."
  }
  assert {
    condition     = one(google_storage_bucket.artifacts.lifecycle_rule[0].condition).matches_prefix == tolist(["state/items/"])
    error_message = "The 3-day rule covers only state/items/, not the re-run records, the binaries or the other state."
  }
  assert {
    condition     = one(google_storage_bucket.artifacts.lifecycle_rule[1].condition).age == 45
    error_message = "GCS deletes a re-run record 45 days after its last write (longer than a workflow run of 35 days with the redelivery window)."
  }
  assert {
    condition     = one(google_storage_bucket.artifacts.lifecycle_rule[1].condition).matches_prefix == tolist(["state/rerun/", "state/maxpar/"])
    error_message = "The 45-day rule covers only the re-run records state/rerun/ and the max-parallel slot records state/maxpar/."
  }
  assert {
    condition     = one(google_storage_bucket.artifacts.lifecycle_rule[2].condition).age == 40
    error_message = "GCS deletes a usage claim 40 days after its last write (longer than a job of 5 days)."
  }
  assert {
    condition     = one(google_storage_bucket.artifacts.lifecycle_rule[2].condition).matches_prefix == tolist(["state/claims/"])
    error_message = "The third rule covers only state/claims/, not the month counts (state/usage/)."
  }
}
