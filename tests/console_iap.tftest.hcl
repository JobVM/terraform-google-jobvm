# The IAP console service (console.tf): off by default (console_iap_members =
# []); when set, a second Cloud Run service NAME-console with IAP enabled,
# JOBVM_ROLE=console, invoker IAM for the IAP service agent only, and
# roles/iap.httpsResourceAccessor for the configured members.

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
  project_id              = "jobvm-fake-project"
  allowed_owners          = ["octo-org"]
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
}

run "off_by_default" {
  command = plan

  assert {
    condition     = keys(google_cloud_run_v2_service.run) == ["controller"]
    error_message = "Without console_iap_members, there is no console Cloud Run service."
  }
  assert {
    condition     = !contains(keys(google_project_service.apis), "iap.googleapis.com") && length(google_project_service_identity.iap) == 0
    error_message = "Without console_iap_members, the IAP API and service identity are not created."
  }
  assert {
    condition     = length(google_cloud_run_v2_service_iam_member.console_iap_invoker) == 0 && length(google_iap_web_cloud_run_service_iam_member.console) == 0
    error_message = "Without console_iap_members, there are no IAP or console invoker grants."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if contains(["JOBVM_CONSOLE", "JOBVM_CONSOLE_TOKEN", "JOBVM_CONSOLE_TOKEN_VERSION", "JOBVM_CONSOLE_IAP_URL", "JOBVM_ROLE"], e.name)]) == 0
    error_message = "Without enable_console or console_iap_members, the controller has no console env variables."
  }
  assert {
    condition     = output.console_url == null
    error_message = "Without enable_console or console_iap_members, console_url is null."
  }
}

run "iap_only" {
  command = apply
  variables {
    console_iap_members = ["user:alice@example.com", "group:platform@example.com"]
  }

  assert {
    condition     = google_cloud_run_v2_service.run["console"].name == "jobvm-console"
    error_message = "The console service is NAME-console."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["console"].iap_enabled == true && !google_cloud_run_v2_service.run["console"].invoker_iam_disabled && google_cloud_run_v2_service.run["console"].ingress == "INGRESS_TRAFFIC_ALL"
    error_message = "The console service has direct IAP on, invoker IAM check on, and all ingress."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["console"].labels == tomap({ jobvm = "console", jobvm-install = "jobvm" })
    error_message = "The console service has jobvm=console so doctor does not count it as a second controller."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["console"].template[0].containers[0].env : e.value if e.name == "JOBVM_ROLE"]) == "console"
    error_message = "The console service has JOBVM_ROLE=console."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_ROLE"]) == 0
    error_message = "The controller service has no JOBVM_ROLE."
  }
  assert {
    condition     = google_cloud_run_v2_service.run["controller"].invoker_iam_disabled && google_cloud_run_v2_service.run["controller"].iap_enabled != true
    error_message = "The controller service stays open without IAP for GitHub webhooks."
  }
  assert {
    condition = alltrue([for k in ["controller", "console"] :
      one([for e in google_cloud_run_v2_service.run[k].template[0].containers[0].env : e.value if e.name == "JOBVM_CONSOLE"]) == "true" &&
      one([for e in google_cloud_run_v2_service.run[k].template[0].containers[0].env : e.value if e.name == "JOBVM_CONSOLE_IAP_URL"]) == "https://jobvm-console-123456789012.us-central1.run.app"
    ])
    error_message = "Both services get JOBVM_CONSOLE=true and JOBVM_CONSOLE_IAP_URL."
  }
  assert {
    condition     = length(google_secret_manager_secret.console_token) == 0 && length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_CONSOLE_TOKEN"]) == 0
    error_message = "With enable_console false, no console token secret is created."
  }
  assert {
    condition     = contains(keys(google_project_service.apis), "iap.googleapis.com") && length(google_project_service_identity.iap) == 1
    error_message = "The IAP API and service identity are enabled."
  }
  assert {
    condition     = google_cloud_run_v2_service_iam_member.console_iap_invoker[0].role == "roles/run.invoker" && google_cloud_run_v2_service_iam_member.console_iap_invoker[0].member == "serviceAccount:service-123456789012@gcp-sa-iap.iam.gserviceaccount.com"
    error_message = "Only the IAP service agent gets roles/run.invoker on NAME-console."
  }
  assert {
    condition     = length(google_iap_web_cloud_run_service_iam_member.console) == 2 && alltrue([for m in google_iap_web_cloud_run_service_iam_member.console : m.role == "roles/iap.httpsResourceAccessor" && m.cloud_run_service_name == "jobvm-console"])
    error_message = "Each member in console_iap_members gets roles/iap.httpsResourceAccessor on NAME-console."
  }
  assert {
    condition     = length(google_project_iam_member.console_viewer) == 5 && length(google_project_iam_member.console_quota_viewer) == 1
    error_message = "The controller service account gets the read-only console viewer roles."
  }
  assert {
    condition     = length(google_cloud_run_v2_service.run["console"].template[0].containers[0].startup_probe) == 0 && google_cloud_run_v2_service.run["console"].template[0].scaling[0].min_instance_count == 0
    error_message = "The console service has no startup probe and 0 minimum instances."
  }
  assert {
    condition     = output.console_url == "${google_cloud_run_v2_service.run["console"].uri}/console"
    error_message = "console_url points to the IAP console service."
  }
}

run "iap_with_token_and_tasks" {
  command = apply
  variables {
    enable_console      = true
    tasks_service       = true
    console_iap_members = ["user:alice@example.com"]
  }

  assert {
    condition     = length(google_cloud_run_v2_service.run) == 3
    error_message = "controller, tasks and console services all exist."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["tasks"].template[0].containers[0].env : e.value if e.name == "JOBVM_ROLE"]) == "tasks" && one([for e in google_cloud_run_v2_service.run["console"].template[0].containers[0].env : e.value if e.name == "JOBVM_ROLE"]) == "console"
    error_message = "tasks and console each have their own JOBVM_ROLE."
  }
  assert {
    condition     = length(google_secret_manager_secret.console_token) == 1
    error_message = "With enable_console true, the console token secret also exists for CLI access."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.name if e.name == "JOBVM_CONSOLE_TOKEN_VERSION"]) == 1
    error_message = "A new console token must make a new revision."
  }
}

run "refuse_all_users" {
  command = plan
  variables {
    console_iap_members = ["allUsers"]
  }
  expect_failures = [var.console_iap_members]
}

run "refuse_all_authenticated_users" {
  command = plan
  variables {
    console_iap_members = ["allAuthenticatedUsers"]
  }
  expect_failures = [var.console_iap_members]
}

run "refuse_invalid_member" {
  command = plan
  variables {
    console_iap_members = ["alice@example.com"]
  }
  expect_failures = [var.console_iap_members]
}

run "refuse_extra_env_role" {
  command = plan
  variables {
    controller_extra_env = {
      JOBVM_ROLE = "console"
    }
  }
  expect_failures = [var.controller_extra_env]
}
