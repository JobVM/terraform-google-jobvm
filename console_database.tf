# --- Database of the console -------------------------------------------------
#
# On by default when the console is on. See https://jobvm.dev/docs/observability
#
# The controller writes one small record for each job, and the sums of each day.
# The console reads them and not the log lines, so its pages are fast and their
# numbers are complete. The data is derived: without the database, the console
# reads the log lines, and a new database is filled from them.
#
# Permissions: the controller service account gets roles/datastore.user with a
# condition on this one database. The runner service account gets nothing. The
# database is never the default database of the project, and no client has
# direct access: it has no Firebase security rules, so Firestore refuses each
# request without an IAM right.
#
# The database needs no index and no TTL policy: each of them holds an apply for
# minutes. The automatic indexes are sufficient, and the controller deletes the
# expired items.
#
# kms_key does not apply to it. So with kms_key, "default" makes no database: no
# store of job data gets another key than the one of the user without a word.

variable "console_database" {
  description = "The database of the admin console. \"default\" (the default): when the console is on, JobVM makes a Firestore database with the name <name>-console in region, and the controller keeps one small record for each job there. The list price is about 0.14 USD in 30 days for 100 jobs a day, 0.33 USD for 1,000 and 2.26 USD for 10,000 (us-central1; other regions up to 2 times this). It is never more than about 5 USD in 30 days (10 USD in the most expensive regions), because console_database_daily_writes limits the use. In a project with no Firestore database, this one can take the free quota of the project (one database for each project): make your own database first, or use \"none\". \"none\": no database; the pages read the logs and are slower. With kms_key, \"default\" is the same as \"none\", because the database cannot use that key; the plan shows a warning. An address, for example \"firestore://PROJECT/DATABASE\": your own database, also in another project; you then give the controller service account roles/datastore.user on it. See https://jobvm.dev/docs/observability."
  type        = string
  default     = "default"
  nullable    = false
  validation {
    condition     = contains(["default", "none"], var.console_database) || can(regex("^[a-z][a-z0-9]*://[A-Za-z0-9._:/-]+$", var.console_database))
    error_message = "console_database must be \"default\", \"none\" or an address such as \"firestore://PROJECT/DATABASE\" with no user, password, query or fragment."
  }
  validation {
    condition     = !startswith(var.console_database, "firestore:") || can(regex("^firestore://([a-z0-9.-]+:)?[a-z][a-z0-9-]{4,28}[a-z0-9]/[a-z][a-z0-9-]{2,61}[a-z0-9]$", var.console_database))
    error_message = "A Firestore address is firestore://PROJECT/DATABASE. The database (default) is not possible: JobVM never writes into it."
  }
}

variable "console_database_daily_writes" {
  description = "The limit of the writes of the console database for one UTC day, for all controller instances together (approximately). The limit of the reads is two times this number. After the limit, the controller stops the writes until the next day, and the pages read the logs; no job is affected. The writes of 100000 (the default) are enough for about 24,000 jobs a day. The reads depend also on the page views: 20,000 jobs and 200 page views in a day make about 229,000 reads, so an install of this size needs a larger value. The default costs at most about 5 USD in 30 days in us-central1. A larger value raises the largest possible cost in proportion."
  type        = number
  default     = 100000
  nullable    = false
  validation {
    condition     = var.console_database_daily_writes >= 1000 && var.console_database_daily_writes <= 100000000 && floor(var.console_database_daily_writes) == var.console_database_daily_writes
    error_message = "console_database_daily_writes must be a whole number from 1000 to 100000000."
  }
}

locals {
  # The regions with a Firestore price in the price data of JobVM (a test
  # compares the two lists). In another region the default is no database.
  console_database_regions = [
    "africa-south1", "asia-east1", "asia-east2", "asia-northeast1",
    "asia-northeast2", "asia-northeast3", "asia-south1", "asia-south2",
    "asia-southeast1", "asia-southeast2", "asia-southeast3", "asia-southeast4",
    "australia-southeast1", "australia-southeast2", "europe-central2", "europe-north1",
    "europe-north2", "europe-southwest1", "europe-west1", "europe-west10",
    "europe-west12", "europe-west2", "europe-west3", "europe-west4",
    "europe-west6", "europe-west8", "europe-west9", "me-central1",
    "me-central2", "me-west1", "northamerica-northeast1", "northamerica-northeast2",
    "northamerica-south1", "southamerica-east1", "southamerica-west1", "us-central1",
    "us-east1", "us-east4", "us-east5", "us-south1",
    "us-west1", "us-west2", "us-west3", "us-west4",
    "us-west8",
  ]
  console_database_kms_off = local.console_on && var.console_database == "default" && local.kms_key != ""
  console_database_on      = local.console_on && var.console_database == "default" && local.kms_key == "" && contains(local.console_database_regions, var.region)
  # The address for the controller. "": no database.
  console_database_address = (
    local.console_database_on ? "firestore://${var.project_id}/${google_firestore_database.console[0].name}" :
    local.console_on && !contains(["default", "none"], var.console_database) ? var.console_database : ""
  )
  console_database_env = local.console_database_address == "" ? {} : {
    JOBVM_CONSOLE_DB              = local.console_database_address
    JOBVM_CONSOLE_DB_DAILY_WRITES = tostring(var.console_database_daily_writes)
    JOBVM_CONSOLE_DB_DAYS         = tostring(var.insights ? var.insights_days : 90)
  }
}

check "console_database_kms" {
  assert {
    condition     = !local.console_database_kms_off
    error_message = "kms_key is set, and the database of the console cannot use this key: JobVM makes no database, and the console pages read the logs (slower). Set console_database = \"none\" to accept this without a warning, or give the address of your own database."
  }
}

# A new API is not ready at once: directly after google_project_service made it,
# Firestore refused the database with "403 Cloud Firestore API has not been used
# in project ... or it is disabled" (measured on 2026-12-24). This wait runs one
# time, before the first database. It runs again only when Terraform turns the
# API on again.
resource "time_sleep" "firestore_api" {
  count           = local.console_database_on ? 1 : 0
  create_duration = "120s"
  triggers = {
    api = google_project_service.apis["firestore.googleapis.com"].id
  }
}

resource "google_firestore_database" "console" {
  count                             = local.console_database_on ? 1 : 0
  project                           = var.project_id
  name                              = "${var.name}-console"
  location_id                       = var.region
  type                              = "FIRESTORE_NATIVE"
  database_edition                  = "STANDARD"
  concurrency_mode                  = "OPTIMISTIC"
  app_engine_integration_mode       = "DISABLED"
  point_in_time_recovery_enablement = "POINT_IN_TIME_RECOVERY_DISABLED"
  # Derived data: a destroy deletes it. The event data has the jobs.
  delete_protection_state = "DELETE_PROTECTION_DISABLED"
  deletion_policy         = "DELETE"
  # The role names the database, so it waits too.
  depends_on = [google_project_service.apis, time_sleep.firestore_api]
}

resource "google_project_iam_member" "console_database" {
  count   = local.console_database_on ? 1 : 0
  project = var.project_id
  role    = "roles/datastore.user"
  member  = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title       = "${var.name}-console-database"
    description = "Only the database of the JobVM console"
    expression  = "resource.name == \"projects/${var.project_id}/databases/${google_firestore_database.console[0].name}\""
  }
}
