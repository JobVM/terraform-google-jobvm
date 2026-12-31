# The destinations of the security notable events of the eBPF plugin
# (ebpf_profiling.tf, ebpf_security_events; https://jobvm.dev/docs/ebpf "Security
# notable events"). An offline plan with mock providers.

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

run "security_default_both" {
  command = plan

  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_SECURITY"] == "bucket,logging"
    error_message = "The default destinations are logging and bucket."
  }
}

run "security_off" {
  command = plan

  variables {
    ebpf_security_events = []
  }

  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_SECURITY"] == "off"
    error_message = "[] turns the destinations off."
  }
}

run "security_bucket_needs_profiles_bucket" {
  command = plan

  variables {
    ebpf_profiles_bucket = false
  }

  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_SECURITY"] == "logging"
    error_message = "Without the profiles bucket, only logging stays."
  }
}

run "security_bad_destination" {
  command = plan

  variables {
    ebpf_security_events = ["mail"]
  }

  expect_failures = [var.ebpf_security_events]
}
