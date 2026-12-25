# The metadata block of the serverless containers (serverless.tf,
# serverless_block_metadata): no JOBVM_BLOCK_METADATA by default, the
# value 1 in each Cloud Run job and service when true. An offline plan
# with mock providers: `tofu test` or `terraform test` in terraform/.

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

run "service_mode_off_by_default" {
  command = plan

  assert {
    condition     = length(google_cloud_run_v2_service.serverless) == 2 && alltrue([for s in google_cloud_run_v2_service.serverless : !contains([for e in s.template[0].containers[0].env : e.name], "JOBVM_BLOCK_METADATA")])
    error_message = "Without serverless_block_metadata, no service has JOBVM_BLOCK_METADATA."
  }
}

run "service_mode_on" {
  command = plan

  variables {
    serverless_block_metadata = true
  }

  assert {
    condition     = length(google_cloud_run_v2_service.serverless) == 2 && alltrue([for s in google_cloud_run_v2_service.serverless : contains([for e in s.template[0].containers[0].env : "${e.name}=${coalesce(e.value, "-")}"], "JOBVM_BLOCK_METADATA=1")])
    error_message = "With serverless_block_metadata = true, each service has JOBVM_BLOCK_METADATA=1."
  }
}

run "job_mode_off_by_default" {
  command = plan

  variables {
    serverless_mode = "job"
  }

  assert {
    condition     = length(google_cloud_run_v2_job.serverless) == 2 && alltrue([for j in google_cloud_run_v2_job.serverless : !contains([for e in j.template[0].template[0].containers[0].env : e.name], "JOBVM_BLOCK_METADATA")])
    error_message = "Without serverless_block_metadata, no Cloud Run job has JOBVM_BLOCK_METADATA."
  }
}

run "job_mode_on" {
  command = plan

  variables {
    serverless_block_metadata = true
    serverless_mode           = "job"
  }

  assert {
    condition     = length(google_cloud_run_v2_job.serverless) == 2 && alltrue([for j in google_cloud_run_v2_job.serverless : contains([for e in j.template[0].template[0].containers[0].env : "${e.name}=${coalesce(e.value, "-")}"], "JOBVM_BLOCK_METADATA=1")])
    error_message = "With serverless_block_metadata = true, each Cloud Run job has JOBVM_BLOCK_METADATA=1."
  }
}
