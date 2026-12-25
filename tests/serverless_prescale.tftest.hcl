# The serverless pre-scale (serverless.tf, serverless_prescale): off by
# default with no IAM and no env; on with a custom role on each service.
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
  serverless_runners      = true
  serverless_images       = { base = "us-central1-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
}

run "prescale_off_by_default" {
  command = plan

  assert {
    condition     = length(google_project_iam_custom_role.controller_prescale) == 0 && length(google_cloud_run_v2_service_iam_member.controller_prescales_serverless) == 0 && length(google_service_account_iam_member.controller_prescale_uses_serverless) == 0
    error_message = "Without serverless_prescale, the controller gets no new IAM."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_SERVERLESS_PRESCALE"]) == 0
    error_message = "Without serverless_prescale, the controller has no JOBVM_SERVERLESS_PRESCALE."
  }
}

run "prescale_on" {
  command = plan

  variables {
    serverless_prescale = true
  }

  assert {
    condition     = toset(google_project_iam_custom_role.controller_prescale[0].permissions) == toset(["run.services.get", "run.services.update"])
    error_message = "The pre-scale role has only the get and update permissions of a service."
  }
  assert {
    condition     = length(google_cloud_run_v2_service.serverless) == 2 && length(google_cloud_run_v2_service_iam_member.controller_prescales_serverless) == 2
    error_message = "The controller gets the pre-scale role on each of the 2 serverless services."
  }
  assert {
    condition     = length(google_service_account_iam_member.controller_prescale_uses_serverless) == 1
    error_message = "The controller can act as the serverless account (the identity of the services) for the update."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_SERVERLESS_PRESCALE"]) == "true"
    error_message = "With serverless_prescale, the controller has JOBVM_SERVERLESS_PRESCALE=true."
  }
  assert {
    condition     = alltrue([for s in google_cloud_run_v2_service.serverless : s.scaling[0].max_instance_count == 50])
    error_message = "The module keeps the service-level maximum."
  }
}

run "prescale_job_mode_no_iam" {
  command = plan

  variables {
    serverless_prescale = true
    serverless_mode     = "job"
  }

  assert {
    condition     = length(google_project_iam_custom_role.controller_prescale) == 0 && length(google_cloud_run_v2_service_iam_member.controller_prescales_serverless) == 0 && length(google_service_account_iam_member.controller_prescale_uses_serverless) == 0
    error_message = "The job mode has no services, so the pre-scale gets no IAM."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_SERVERLESS_PRESCALE"]) == 0
    error_message = "The job mode has no pre-scale."
  }
}
