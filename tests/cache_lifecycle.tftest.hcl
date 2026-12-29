# The lifecycle rules of the cache bucket: the expiry by last access
# (daysSinceCustomTime) and the age limit (https://jobvm.dev/docs/cache, "Expiry by last
# access"). An offline plan with mock providers: `tofu test` or
# `terraform test` in terraform/.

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

run "default_last_access" {
  command = plan

  assert {
    condition     = length(google_storage_bucket.cache[0].lifecycle_rule) == 3
    error_message = "The default has three rules: the uploads, the last access and the age limit."
  }
  assert {
    condition     = one(google_storage_bucket.cache[0].lifecycle_rule[1].condition).days_since_custom_time == 7
    error_message = "The default deletes an entry 7 days after the last access."
  }
  assert {
    condition     = one(google_storage_bucket.cache[0].lifecycle_rule[2].condition).age == 30
    error_message = "The default age limit is cache_max_age_days (30)."
  }
  assert {
    condition     = local.cache_access_days == 7 && local.cache_max_age == 30
    error_message = "The locals of the expiry by last access."
  }
}

run "last_access_off" {
  command = plan

  variables {
    cache_expire_after_last_access_days = 0
    cache_retention_days                = 5
  }

  assert {
    condition     = length(google_storage_bucket.cache[0].lifecycle_rule) == 2
    error_message = "Off: only the uploads rule and the age rule."
  }
  assert {
    condition     = one(google_storage_bucket.cache[0].lifecycle_rule[1].condition).age == 5
    error_message = "Off: the age rule is cache_retention_days, as before."
  }
}

run "own_values" {
  command = plan

  variables {
    cache_expire_after_last_access_days = 14
    cache_max_age_days                  = 60
  }

  assert {
    condition     = one(google_storage_bucket.cache[0].lifecycle_rule[1].condition).days_since_custom_time == 14 && one(google_storage_bucket.cache[0].lifecycle_rule[2].condition).age == 60
    error_message = "The rules use the two variables."
  }
}

run "cap_below_last_access" {
  command = plan

  variables {
    cache_expire_after_last_access_days = 14
    cache_max_age_days                  = 7
  }

  expect_failures = [google_storage_bucket.cache]
}
