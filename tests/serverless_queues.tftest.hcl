# The serverless queues (serverless.tf): the number of queues, their
# names, and the dispatch rate of each queue without and with
# serverless_dispatch_rate. An offline plan with mock
# providers: `tofu test` or `terraform test` in terraform/.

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
  serverless_runners      = true
  serverless_images       = { base = "us-central1-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
}

run "dispatch_rate_default" {
  command = plan

  assert {
    condition     = length(google_cloud_tasks_queue.serverless) == 16 && alltrue([for q in google_cloud_tasks_queue.serverless : q.rate_limits[0].max_dispatches_per_second == 50])
    error_message = "Without serverless_dispatch_rate, each of the 16 serverless queues sends at most 50 requests per second, as before."
  }
  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.serverless : q.retry_config[0].min_backoff == "1s" && q.retry_config[0].max_backoff == "1s"])
    error_message = "The serverless queues keep the constant retry of 1 s."
  }
}

run "dispatch_rate_set" {
  command = plan

  variables {
    serverless_dispatch_rate = 8
  }

  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.serverless : q.rate_limits[0].max_dispatches_per_second == 0.5])
    error_message = "serverless_dispatch_rate 8 over 16 queues gives 0.5 requests per second for each queue."
  }
}

# The default: 16 queues in use. Queue 0 keeps the name of an install
# with one queue. Each queue gets an equal part of the concurrent
# dispatches: 2 services x 50 / 16, rounded up.
run "queue_shards_default" {
  # apply, not plan: Terraform gives the mock values only after an apply
  # (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply

  assert {
    condition     = google_cloud_tasks_queue.serverless[0].name == "jobvm-sl-${random_id.bucket.hex}" && google_cloud_tasks_queue.serverless[15].name == "jobvm-sl-${random_id.bucket.hex}-15"
    error_message = "The serverless queues are NAME-sl-HEX, then NAME-sl-HEX-1 to -15."
  }
  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.serverless : q.rate_limits[0].max_concurrent_dispatches == 7])
    error_message = "Each of the 16 queues gets ceil(2 x 50 / 16) = 7 concurrent dispatches."
  }
  assert {
    condition     = sum([for q in google_cloud_tasks_queue.serverless : q.rate_limits[0].max_concurrent_dispatches]) == 112
    error_message = "The 16 queues allow 112 open requests: the 100 instances + 12 (less than 16) of the round up."
  }
  assert {
    condition     = length(google_cloud_tasks_queue_iam_member.controller_views_serverless) == 16
    error_message = "The controller can view each of the 16 serverless queues."
  }
}

# A small install: 2 services x 3 instances = 6 over 16 queues. Each queue
# allows at least 1, so the queues in use allow 16 open requests, more
# than the 6 instances. The round up allows at most 15 (shards - 1) more
# than the instances; the extra requests get HTTP 429 and a retry.
run "queue_concurrent_small" {
  command = plan

  variables {
    serverless_max_instances = 3
  }

  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.serverless : q.rate_limits[0].max_concurrent_dispatches == 1])
    error_message = "6 instances over 16 queues: ceil(6 / 16) = 1 concurrent dispatch for each queue."
  }
  assert {
    condition     = sum([for q in google_cloud_tasks_queue.serverless : q.rate_limits[0].max_concurrent_dispatches]) <= 2 * 3 + 16 - 1
    error_message = "The 16 queues in use allow at most the instances (6) + 15 open requests."
  }
}

# A lower serverless_queue_shards deletes no queue. Cloud Tasks blocks the
# name of a deleted queue for up to 3 days, and a later higher value
# could not make the queue again. The rate and the concurrent dispatches
# use the number of queues in use.
run "queue_shards_lower_keeps_queues" {
  command = plan

  variables {
    serverless_queue_shards  = 4
    serverless_dispatch_rate = 6
  }

  assert {
    condition     = length(google_cloud_tasks_queue.serverless) == 16 && length(google_cloud_tasks_queue_iam_member.controller_views_serverless) == 16
    error_message = "With serverless_queue_shards 4, the module keeps all 16 queues and their IAM members."
  }
  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.serverless : q.rate_limits[0].max_dispatches_per_second == 1.5 && q.rate_limits[0].max_concurrent_dispatches == 25])
    error_message = "With 4 queues in use: 6 / 4 = 1.5 requests per second and ceil(2 x 50 / 4) = 25 concurrent dispatches for each queue."
  }
}

run "queue_shards_refused" {
  command = plan

  variables {
    serverless_queue_shards = 17
  }

  expect_failures = [var.serverless_queue_shards]
}

# serverless_queue_name_suffix gives new queue names, for example after
# a delete (the names stay blocked for up to 3 days).
run "queue_name_suffix" {
  command = plan

  variables {
    serverless_queue_name_suffix = "b"
  }

  assert {
    condition     = google_cloud_tasks_queue.serverless[0].name == "jobvm-sl-${random_id.bucket.hex}-b" && google_cloud_tasks_queue.serverless[1].name == "jobvm-sl-${random_id.bucket.hex}-b-1"
    error_message = "With the suffix b, the queues are NAME-sl-HEX-b, then NAME-sl-HEX-b-1 and so on."
  }
}

# A suffix that starts with a digit could give the name of an old shard
# (NAME-sl-HEX-1), which can be blocked.
run "queue_name_suffix_refused" {
  command = plan

  variables {
    serverless_queue_name_suffix = "1"
  }

  expect_failures = [var.serverless_queue_name_suffix]
}

run "dispatch_rate_refused" {
  command = plan

  variables {
    serverless_dispatch_rate = -1
  }

  expect_failures = [var.serverless_dispatch_rate]
}

# A burst test on a test install (2026-11-29): without a service-level
# maximum, Cloud Run set one (20 for 1 vCPU, 10 for 2 vCPU), and the
# provider kept it. It limited each burst to 20 jobs at the same time,
# below the template maximum of 50. The module now sets the
# service-level maximum to serverless_max_instances.
run "service_max_default" {
  command = plan

  assert {
    condition     = length(google_cloud_run_v2_service.serverless) == 2 && alltrue([for s in google_cloud_run_v2_service.serverless : s.scaling[0].max_instance_count == 50 && s.template[0].scaling[0].max_instance_count == 50])
    error_message = "Each serverless service (1 vCPU and 2 vCPU) has the service-level maximum and the template maximum of serverless_max_instances (50)."
  }
}

run "service_max_set" {
  command = plan

  variables {
    serverless_max_instances = 120
  }

  assert {
    condition     = alltrue([for s in google_cloud_run_v2_service.serverless : s.scaling[0].max_instance_count == 120 && s.template[0].scaling[0].max_instance_count == 120])
    error_message = "The service-level maximum of each shape is serverless_max_instances."
  }
}

# The task logs of the serverless queues: off by default. A ratio above 0
# gives each queue the logging config.
run "queue_log_default" {
  command = plan

  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.serverless : length(q.stackdriver_logging_config) == 0])
    error_message = "Without serverless_queue_log_ratio, the serverless queues have no logging config (no task logs)."
  }
}

run "queue_log_set" {
  command = plan

  variables {
    serverless_queue_log_ratio = 1
  }

  assert {
    condition     = length(google_cloud_tasks_queue.serverless) == 16 && alltrue([for q in google_cloud_tasks_queue.serverless : q.stackdriver_logging_config[0].sampling_ratio == 1])
    error_message = "serverless_queue_log_ratio 1 logs all operations of each of the 16 serverless queues."
  }
}

run "queue_log_refused" {
  command = plan

  variables {
    serverless_queue_log_ratio = 1.5
  }

  expect_failures = [var.serverless_queue_log_ratio]
}
