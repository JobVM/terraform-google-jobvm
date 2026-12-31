# The execution environment of the serverless services (serverless.tf,
# serverless_execution_environment): gen2 by default, gen1 on request,
# other values refused. Cloud Run jobs stay gen2. An offline plan with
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
  serverless_runners      = true
  serverless_images       = { base = "us-central1-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
}

run "gen2_by_default" {
  command = plan

  assert {
    condition     = length(google_cloud_run_v2_service.serverless) == 2 && alltrue([for s in google_cloud_run_v2_service.serverless : s.template[0].execution_environment == "EXECUTION_ENVIRONMENT_GEN2"])
    error_message = "Without serverless_execution_environment, each serverless service is gen2."
  }
}

run "gen1_on_request" {
  command = plan

  variables {
    serverless_execution_environment = "gen1"
  }

  assert {
    condition     = length(google_cloud_run_v2_service.serverless) == 2 && alltrue([for s in google_cloud_run_v2_service.serverless : s.template[0].execution_environment == "EXECUTION_ENVIRONMENT_GEN1"])
    error_message = "With serverless_execution_environment = gen1, each serverless service is gen1."
  }
}

run "job_mode_stays_gen2" {
  command = plan

  variables {
    serverless_execution_environment = "gen1"
    serverless_mode                  = "job"
  }

  assert {
    condition     = length(google_cloud_run_v2_job.serverless) == 2 && alltrue([for j in google_cloud_run_v2_job.serverless : j.template[0].template[0].execution_environment == "EXECUTION_ENVIRONMENT_GEN2"])
    error_message = "Cloud Run jobs always use gen2."
  }
}

run "other_value_refused" {
  command = plan

  variables {
    serverless_execution_environment = "gen3"
  }

  expect_failures = [var.serverless_execution_environment]
}
