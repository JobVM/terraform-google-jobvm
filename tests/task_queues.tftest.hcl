# The launch queues and the completion queues (main.tf): the module
# always makes 16 of each, and the controller uses the first
# tasks_queue_shards and tasks_completion_queue_shards of them. Thus a
# lower value deletes no queue (Cloud Tasks blocks the name of a deleted
# queue for up to 3 days). An offline plan with mock providers:
# `tofu test` or `terraform test` in terraform/.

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

# A plan does not know the queue IDs. These values make the IDs known, so
# that the tests can count the queues in the controller env. All shards
# of one resource get the same ID.
override_resource {
  target = google_cloud_tasks_queue.launch
  values = {
    id = "projects/jobvm-fake-project/locations/us-central1/queues/launch"
  }
}

override_resource {
  target = google_cloud_tasks_queue.launch_shard
  values = {
    id = "projects/jobvm-fake-project/locations/us-central1/queues/launch-shard"
  }
}

override_resource {
  target = google_cloud_tasks_queue.completion
  values = {
    id = "projects/jobvm-fake-project/locations/us-central1/queues/done"
  }
}

# The defaults: 16 launch queues and 2 completion queues in use, of 16
# each. The names of the queues do not change.
run "defaults" {
  # apply, not plan: Terraform gives the mock values only after an apply
  # (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply

  assert {
    condition     = length(google_cloud_tasks_queue.launch_shard) == 15 && length(google_cloud_tasks_queue_iam_member.controller_viewer_shard) == 15
    error_message = "The module makes shard 0 and the shards 1 to 15 of the launch queues, each with its IAM member."
  }
  assert {
    condition     = google_cloud_tasks_queue.launch.name == "jobvm-tasks-${random_id.bucket.hex}" && google_cloud_tasks_queue.launch_shard[0].name == "jobvm-tasks-${random_id.bucket.hex}-1" && google_cloud_tasks_queue.launch_shard[14].name == "jobvm-tasks-${random_id.bucket.hex}-15"
    error_message = "The launch queues are NAME-tasks-HEX, then NAME-tasks-HEX-1 to -15."
  }
  assert {
    condition     = length(google_cloud_tasks_queue.completion) == 16 && length(google_cloud_tasks_queue_iam_member.controller_viewer_completion) == 16
    error_message = "The module makes 16 completion queues, each with its IAM member."
  }
  assert {
    condition     = google_cloud_tasks_queue.completion[0].name == "jobvm-done-${random_id.bucket.hex}-0" && google_cloud_tasks_queue.completion[15].name == "jobvm-done-${random_id.bucket.hex}-15"
    error_message = "The completion queues are NAME-done-HEX-0 to -15."
  }
  assert {
    condition     = alltrue([for q in concat([google_cloud_tasks_queue.launch], google_cloud_tasks_queue.launch_shard) : q.rate_limits[0].max_concurrent_dispatches == 7])
    error_message = "The 16 launch queues share 100 open dispatches: 7 for each queue (rounded up)."
  }
  assert {
    condition     = local.tasks_queue_ids == join(",", concat(["projects/jobvm-fake-project/locations/us-central1/queues/launch"], [for i in range(15) : "projects/jobvm-fake-project/locations/us-central1/queues/launch-shard"]))
    error_message = "JOBVM_TASKS_QUEUE has shard 0 and the shards 1 to 15."
  }
  assert {
    condition     = length(split(",", local.tasks_completion_queue_ids)) == 2
    error_message = "JOBVM_TASKS_COMPLETION_QUEUE has 2 completion queues."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_TASKS_QUEUE"]) == local.tasks_queue_ids
    error_message = "The controller gets the launch queues in use in JOBVM_TASKS_QUEUE."
  }
}

# The value of 1.3.0 (a rollback): the same 16 queues, the first 4 in use.
# So a task that waits in one of the other queues still runs.
run "rollback_keeps_queues" {
  command = plan

  variables {
    tasks_queue_shards = 4
  }

  assert {
    condition     = length(google_cloud_tasks_queue.launch_shard) == 15 && length(split(",", local.tasks_queue_ids)) == 4
    error_message = "With 4 launch queues in use, the module keeps all 16."
  }
}

# A lower value deletes no queue. The controller gets the first queues.
run "lower_keeps_queues" {
  command = plan

  variables {
    tasks_queue_shards            = 1
    tasks_completion_queue_shards = 1
  }

  assert {
    condition     = length(google_cloud_tasks_queue.launch_shard) == 15 && length(google_cloud_tasks_queue.completion) == 16
    error_message = "With 1 queue in use for each set, the module keeps all 16 queues of each set."
  }
  assert {
    condition     = local.tasks_queue_ids == "projects/jobvm-fake-project/locations/us-central1/queues/launch" && local.tasks_completion_queue_ids == "projects/jobvm-fake-project/locations/us-central1/queues/done"
    error_message = "With 1 for each set, JOBVM_TASKS_QUEUE has only shard 0, and JOBVM_TASKS_COMPLETION_QUEUE has only completion queue 0."
  }
  assert {
    condition     = google_cloud_tasks_queue.launch.rate_limits[0].max_concurrent_dispatches == 100 && google_cloud_tasks_queue.completion[0].rate_limits[0].max_concurrent_dispatches == 25
    error_message = "One launch queue gets all 100 dispatches, and one completion queue all 25."
  }
}

# The highest values: the controller uses all 16 queues of each set.
run "highest" {
  command = plan

  variables {
    tasks_queue_shards            = 16
    tasks_completion_queue_shards = 16
  }

  assert {
    condition     = length(split(",", local.tasks_queue_ids)) == 16 && length(split(",", local.tasks_completion_queue_ids)) == 16
    error_message = "With 16 for each set, the controller gets all 16 queues of each set."
  }
}

run "launch_shards_refused" {
  command = plan

  variables {
    tasks_queue_shards = 17
  }

  expect_failures = [var.tasks_queue_shards]
}

run "completion_shards_refused" {
  command = plan

  variables {
    tasks_completion_queue_shards = 17
  }

  expect_failures = [var.tasks_completion_queue_shards]
}
