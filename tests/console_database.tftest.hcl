# The database of the console (console_database.tf): on by default with the
# console, and only with new resources. An offline plan with mock providers.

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

run "no_console" {
  command = plan
  assert {
    condition     = length(google_firestore_database.console) == 0 && length(google_project_iam_member.console_database) == 0 && length(local.console_database_env) == 0 && !contains(keys(google_project_service.apis), "firestore.googleapis.com")
    error_message = "No console: no database, no role, no API and no environment entry."
  }
}

run "default" {
  command = apply
  variables {
    enable_console = true
  }
  assert {
    condition     = google_firestore_database.console[0].name == "jobvm-console" && google_firestore_database.console[0].location_id == "us-central1" && google_firestore_database.console[0].type == "FIRESTORE_NATIVE" && google_firestore_database.console[0].deletion_policy == "DELETE"
    error_message = "The database has its own name, in the region of the install."
  }
  assert {
    condition     = google_project_iam_member.console_database[0].role == "roles/datastore.user" && google_project_iam_member.console_database[0].condition[0].expression == "resource.name == \"projects/jobvm-fake-project/databases/jobvm-console\""
    error_message = "The role applies to this database only."
  }
  assert {
    condition     = google_project_iam_member.console_database[0].member == "serviceAccount:${google_service_account.controller.email}" && !contains([for m in google_project_iam_member.runner : m.role], "roles/datastore.user")
    error_message = "Only the controller gets the role."
  }
  assert {
    condition = alltrue([for k, v in {
      JOBVM_CONSOLE_DB              = "firestore://jobvm-fake-project/jobvm-console"
      JOBVM_CONSOLE_DB_DAILY_WRITES = "100000"
      JOBVM_CONSOLE_DB_DAYS         = "400"
    } : local.vendortel_env[k] == v])
    error_message = "The controller has the address, the limit and the retention."
  }
  assert {
    condition     = contains(keys(google_project_service.apis), "firestore.googleapis.com")
    error_message = "The API is on."
  }
  assert {
    condition     = length(time_sleep.firestore_api) == 1 && time_sleep.firestore_api[0].create_duration == "120s" && time_sleep.firestore_api[0].destroy_duration == null && time_sleep.firestore_api[0].triggers["api"] == google_project_service.apis["firestore.googleapis.com"].id
    error_message = "A new Firestore API needs a wait before the database, one time for each new API."
  }
}

run "iap_console" {
  command = plan
  variables {
    console_iap_members = ["user:alice@example.com"]
    insights            = true
    insights_days       = 200
  }
  assert {
    condition     = length(google_firestore_database.console) == 1 && local.console_database_env["JOBVM_CONSOLE_DB_DAYS"] == "200"
    error_message = "The IAP console has the database too, with the retention of the event data."
  }
}

run "none" {
  command = plan
  variables {
    enable_console   = true
    console_database = "none"
  }
  assert {
    condition     = length(google_firestore_database.console) == 0 && length(google_project_iam_member.console_database) == 0 && length(time_sleep.firestore_api) == 0 && length(local.console_database_env) == 0
    error_message = "none: no resource and no environment entry."
  }
}

run "address" {
  command = plan
  variables {
    enable_console   = true
    console_database = "firestore://other-project/my-database"
  }
  assert {
    condition     = length(google_firestore_database.console) == 0 && length(google_project_iam_member.console_database) == 0 && local.console_database_env["JOBVM_CONSOLE_DB"] == "firestore://other-project/my-database"
    error_message = "An address: the controller gets it, and the module makes nothing."
  }
}

run "kms_key" {
  command = plan
  variables {
    enable_console = true
    kms_key        = "projects/kms-project/locations/us-central1/keyRings/jobvm/cryptoKeys/disks"
  }
  expect_failures = [check.console_database_kms]
  assert {
    condition     = length(google_firestore_database.console) == 0 && length(google_project_iam_member.console_database) == 0 && length(local.console_database_env) == 0 && !contains(keys(google_project_service.apis), "firestore.googleapis.com")
    error_message = "kms_key: no database with another key."
  }
}

run "kms_key_none" {
  command = plan
  variables {
    enable_console   = true
    console_database = "none"
    kms_key          = "projects/kms-project/locations/us-central1/keyRings/jobvm/cryptoKeys/disks"
  }
  assert {
    condition     = length(google_firestore_database.console) == 0
    error_message = "none accepts it, with no warning."
  }
}

run "kms_key_own_address" {
  command = plan
  variables {
    enable_console   = true
    console_database = "firestore://other-project/my-database"
    kms_key          = "projects/kms-project/locations/us-central1/keyRings/jobvm/cryptoKeys/disks"
  }
  assert {
    condition     = local.console_database_env["JOBVM_CONSOLE_DB"] == "firestore://other-project/my-database"
    error_message = "An address of the user works with kms_key."
  }
}

run "region_without_firestore" {
  command = plan
  variables {
    enable_console = true
    region         = "us-newregion1"
    zones          = ["us-newregion1-a", "us-newregion1-b"]
  }
  assert {
    condition     = length(google_firestore_database.console) == 0 && length(local.console_database_env) == 0
    error_message = "A region with no Firestore price: no database, and no failed apply."
  }
}

run "default_database_refused" {
  command = plan
  variables {
    console_database = "firestore://other-project/(default)"
  }
  expect_failures = [var.console_database]
}

run "secret_refused" {
  command = plan
  variables {
    console_database = "postgres://user:password@host/db"
  }
  expect_failures = [var.console_database]
}

run "limit_refused" {
  command = plan
  variables {
    console_database_daily_writes = 0
  }
  expect_failures = [var.console_database_daily_writes]
}
