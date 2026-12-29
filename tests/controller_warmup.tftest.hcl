# The warm-up of a new controller instance (main.tf): the startup probe
# on /healthz/startup and controller_min_instances. An offline plan with
# mock providers: `tofu test` or `terraform test` in terraform/.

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

run "defaults" {
  command = plan
  variables {
    tasks_service = true
  }

  assert {
    condition     = google_cloud_run_v2_service.run["controller"].template[0].scaling[0].min_instance_count == 0 && google_cloud_run_v2_service.run["tasks"].template[0].scaling[0].min_instance_count == 0
    error_message = "By default, the controller and the tasks service keep no warm instances (no change for an existing install)."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["controller"].template[0].containers[0].startup_probe[0].http_get[0].path == "/healthz/startup"
    error_message = "The controller service has the HTTP startup probe on /healthz/startup."
  }
  assert {
    condition = (google_cloud_run_v2_service.run["controller"].template[0].containers[0].startup_probe[0].period_seconds *
    google_cloud_run_v2_service.run["controller"].template[0].containers[0].startup_probe[0].failure_threshold) == 240
    error_message = "The startup probe waits up to 240 s, the same as the default TCP probe."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["controller"].template[0].containers[0].startup_probe[0].period_seconds == 1
    error_message = "The startup probe asks each second: a ready instance waits less for its first request."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["controller"].template[0].containers[0].resources[0].startup_cpu_boost && google_cloud_run_v2_service.run["controller"].template[0].containers[0].resources[0].cpu_idle
    error_message = "The controller gets more CPU at its start and no CPU between the requests."
  }
  assert {
    condition     = length(google_cloud_run_v2_service.run["tasks"].template[0].containers[0].startup_probe) == 0
    error_message = "The tasks service keeps the default TCP probe."
  }
}

run "min_instances" {
  command = plan
  variables {
    tasks_service            = true
    controller_min_instances = 2
  }

  assert {
    condition     = google_cloud_run_v2_service.run["controller"].template[0].scaling[0].min_instance_count == 2
    error_message = "controller_min_instances sets the min instances of the controller service."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["tasks"].template[0].scaling[0].min_instance_count == 0
    error_message = "controller_min_instances does not change the tasks service."
  }
}

run "probe_off" {
  command = plan
  variables {
    controller_startup_probe = false
  }

  assert {
    condition     = length(google_cloud_run_v2_service.run["controller"].template[0].containers[0].startup_probe) == 0
    error_message = "controller_startup_probe = false removes the probe (an older controller image)."
  }
}

run "min_instances_over_max_refused" {
  command = plan
  variables {
    controller_min_instances = 11
  }
  expect_failures = [var.controller_min_instances]
}
