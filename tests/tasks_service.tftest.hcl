# The tasks service (tasks_service.tf): off by default with no change of
# the task URLs; on, a second Cloud Run service with an IAM check, the
# task URLs on it and the higher dispatch limit. An offline plan with mock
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
}

run "off_by_default" {
  command = plan

  assert {
    condition     = keys(google_cloud_run_v2_service.run) == ["controller"]
    error_message = "Without tasks_service, there is one Cloud Run service."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_TASKS_URL" || e.name == "JOBVM_ROLE"]) == 0
    error_message = "Without tasks_service, the controller has no JOBVM_TASKS_URL and no JOBVM_ROLE."
  }
  assert {
    condition     = google_cloud_scheduler_job.janitor.http_target[0].uri == "https://jobvm-controller-123456789012.us-central1.run.app/tasks/janitor"
    error_message = "Without tasks_service, the janitor calls the controller service."
  }
  assert {
    condition     = google_cloud_tasks_queue.launch.rate_limits[0].max_concurrent_dispatches == 7
    error_message = "Without tasks_service, the 16 queues share 100 open dispatches (7 each, rounded up)."
  }
  assert {
    condition     = length(google_cloud_tasks_queue.completion) == 16 && alltrue([for q in google_cloud_tasks_queue.completion : q.rate_limits[0].max_concurrent_dispatches == 13])
    error_message = "Without tasks_service, the 2 completion queues in use share 25 open dispatches (a quarter of 100). The module makes 16."
  }
  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.completion : q.retry_config[0].max_attempts == 20 && q.retry_config[0].max_retry_duration == "3600s"])
    error_message = "The completion queues have the retry window of the launch queues."
  }
  assert {
    condition     = length(google_cloud_tasks_queue_iam_member.controller_viewer_completion) == 16
    error_message = "The controller has roles/cloudtasks.viewer on each completion queue, as on the launch queues."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_TASKS_COMPLETION_QUEUE"]) == 1
    error_message = "The controller gets the completion queues in JOBVM_TASKS_COMPLETION_QUEUE."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["controller"].invoker_iam_disabled && google_cloud_run_v2_service.run["controller"].template[0].max_instance_request_concurrency == 40
    error_message = "The controller service keeps its settings."
  }
  assert {
    condition     = length(google_cloud_run_v2_service_iam_member.tasks_invoker) == 0 && output.tasks_service_url == null
    error_message = "Without tasks_service, there is no invoker grant and no tasks URL."
  }
}

run "on" {
  # apply, not plan: Terraform gives the mock values only after an apply
  # (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply
  variables {
    tasks_service = true
  }

  assert {
    condition     = google_cloud_run_v2_service.run["tasks"].name == "jobvm-tasks"
    error_message = "The tasks service is NAME-tasks."
  }
  assert {
    condition     = !google_cloud_run_v2_service.run["tasks"].invoker_iam_disabled && google_cloud_run_v2_service.run["tasks"].ingress == "INGRESS_TRAFFIC_INTERNAL_ONLY"
    error_message = "The tasks service has the IAM check of Cloud Run and internal ingress."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["tasks"].custom_audiences == tolist(["https://jobvm-controller-123456789012.us-central1.run.app"])
    error_message = "The tasks service accepts the controller URL as the OIDC audience."
  }
  assert {
    condition     = google_cloud_run_v2_service_iam_member.tasks_invoker[0].role == "roles/run.invoker" && google_cloud_run_v2_service_iam_member.tasks_invoker[0].member == "serviceAccount:jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    error_message = "Only the controller service account can call the tasks service."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["tasks"].template[0].containers[0].env : e.value if e.name == "JOBVM_ROLE"]) == "tasks"
    error_message = "The tasks service has JOBVM_ROLE=tasks."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_ROLE"]) == 0
    error_message = "The controller service has no JOBVM_ROLE."
  }
  assert {
    condition = alltrue([for k in ["controller", "tasks"] :
    one([for e in google_cloud_run_v2_service.run[k].template[0].containers[0].env : e.value if e.name == "JOBVM_TASKS_URL"]) == "https://jobvm-tasks-123456789012.us-central1.run.app"])
    error_message = "Both services send the tasks to the tasks service."
  }
  assert {
    condition = alltrue([for k in ["controller", "tasks"] :
    one([for e in google_cloud_run_v2_service.run[k].template[0].containers[0].env : e.value if e.name == "JOBVM_SERVICE_URL"]) == "https://jobvm-controller-123456789012.us-central1.run.app"])
    error_message = "Both services keep the controller URL in JOBVM_SERVICE_URL (the OIDC audience)."
  }
  assert {
    condition = (length(google_cloud_run_v2_service.run["tasks"].template[0].containers[0].env) ==
    length(google_cloud_run_v2_service.run["controller"].template[0].containers[0].env) + 1)
    error_message = "The tasks service has the env of the controller plus JOBVM_ROLE."
  }
  assert {
    condition     = google_cloud_scheduler_job.janitor.http_target[0].uri == "https://jobvm-tasks-123456789012.us-central1.run.app/tasks/janitor" && google_cloud_scheduler_job.janitor.http_target[0].oidc_token[0].audience == "https://jobvm-controller-123456789012.us-central1.run.app"
    error_message = "The janitor calls the tasks service with the controller URL as the audience."
  }
  assert {
    condition     = google_cloud_tasks_queue.launch.rate_limits[0].max_concurrent_dispatches == 25
    error_message = "With tasks_service, the 16 queues share 400 open dispatches (25 each)."
  }
  assert {
    condition     = alltrue([for q in google_cloud_tasks_queue.completion : q.rate_limits[0].max_concurrent_dispatches == 50])
    error_message = "With tasks_service, the 2 completion queues share 100 open dispatches (a quarter of 400)."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["tasks"].template[0].max_instance_request_concurrency == 40 && google_cloud_run_v2_service.run["tasks"].template[0].scaling[0].max_instance_count == 13 && google_cloud_run_v2_service.run["tasks"].template[0].timeout == "600s"
    error_message = "The defaults of the tasks service limits."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["controller"].ingress == "INGRESS_TRAFFIC_ALL" && google_cloud_run_v2_service.run["controller"].invoker_iam_disabled
    error_message = "The controller service stays open for the GitHub webhooks."
  }
}

run "on_ingress_all" {
  command = plan
  variables {
    tasks_service         = true
    tasks_service_ingress = "all"
  }
  assert {
    condition     = google_cloud_run_v2_service.run["tasks"].ingress == "INGRESS_TRAFFIC_ALL" && !google_cloud_run_v2_service.run["tasks"].invoker_iam_disabled
    error_message = "With ingress all, the IAM check stays."
  }
}

run "dispatches_over_slots_refused" {
  command = plan
  variables {
    tasks_service               = true
    tasks_service_max_instances = 5
  }
  expect_failures = [google_cloud_run_v2_service_iam_member.tasks_invoker, check.tasks_service_completion_slots]
}

run "completion_queue_shards" {
  command = plan
  variables {
    tasks_completion_queue_shards = 1
  }
  assert {
    condition     = length(google_cloud_tasks_queue.completion) == 16 && google_cloud_tasks_queue.completion[0].rate_limits[0].max_concurrent_dispatches == 25
    error_message = "One completion queue in use has all 25 completion dispatches. The module still makes 16."
  }
}

run "completion_slots_warn_only" {
  command = plan
  variables {
    tasks_service               = true
    tasks_service_max_instances = 10
  }
  # 40 x 10 = 400 slots: enough for the launch queues, not for the
  # completion queues too. The check warns; the plan does not fail.
  expect_failures = [check.tasks_service_completion_slots]
}

run "completion_slots_rounded_shards" {
  command = plan
  variables {
    tasks_service               = true
    tasks_queue_shards          = 3
    tasks_service_concurrency   = 50
    tasks_service_max_instances = 10
  }
  # 50 x 10 = 500 slots. 400 launch dispatches over 3 queues are
  # 3 x 134 = 402, plus 2 x 50 completion dispatches: 502. The check
  # uses the rounded sum (review 2026-11-28 afternoon, finding 20).
  # Before, it used 400 + 100 = 500 and did not warn.
  assert {
    condition     = google_cloud_tasks_queue.launch.rate_limits[0].max_concurrent_dispatches == 134
    error_message = "400 dispatches over 3 launch queues give 134 for each queue."
  }
  expect_failures = [check.tasks_service_completion_slots]
}
