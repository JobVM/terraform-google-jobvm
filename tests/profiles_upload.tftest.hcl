# The upload of the per-job profile files (ebpf_profiling.tf): the runner service account has no role on the
# profiles bucket; the controller signs a POST policy for each VM. An
# offline plan with mock providers: `tofu test` or `terraform test` in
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
}

run "default_signed_policy" {
  # apply, not plan: Terraform gives the mock values only after an apply
  # (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply

  assert {
    condition     = length(google_storage_bucket_iam_member.runner_profiles) == 0
    error_message = "The runner service account must have no role on the profiles bucket."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.controller_profiles_create) == 1 && google_storage_bucket_iam_member.controller_profiles_create[0].role == "roles/storage.objectCreator"
    error_message = "The controller (the signer) creates the objects of the signed uploads."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.controller_profiles_report) == 1 && strcontains(google_storage_bucket_iam_member.controller_profiles_report[0].condition[0].expression, "/cpu.pb.gz") && strcontains(google_storage_bucket_iam_member.controller_profiles_report[0].condition[0].expression, "/offcpu.pb.gz") && !strcontains(google_storage_bucket_iam_member.controller_profiles_report[0].condition[0].expression, "net.jsonl")
    error_message = "The controller reads profile.json and the pprof files (the console flame graph), and no other file."
  }
  assert {
    condition     = length(google_service_account_iam_member.controller_signs_as_self) == 1
    error_message = "The controller signs the upload policies with signBlob on itself."
  }
  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_LEGACY_UPLOAD"] == "false" && local.ebpf_profiling_env["JOBVM_EBPF_UPLOAD_SIGNER"] == "jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    error_message = "The controller env names the signer, and the legacy upload is off."
  }
  assert {
    condition     = contains(split(",", local.ebpf_profiling_env["JOBVM_EBPF_PROFILING"]), "cache-use") && contains(split(",", local.ebpf_profiling_env["JOBVM_EBPF_PROFILING"]), "build")
    error_message = "The part cache-use is on by default (https://jobvm.dev/docs/ebpf \"Cache content use\"), as the other parts."
  }
}

run "legacy_upload" {
  command = plan

  variables {
    ebpf_profiles_legacy_upload = true
  }

  assert {
    condition     = length(google_storage_bucket_iam_member.runner_profiles) == 1 && google_storage_bucket_iam_member.runner_profiles[0].role == "roles/storage.objectCreator"
    error_message = "ebpf_profiles_legacy_upload gives the runner service account the old create role."
  }
  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_LEGACY_UPLOAD"] == "true"
    error_message = "The doctor reads the legacy flag."
  }
}

# The opt-in profile export (https://jobvm.dev/docs/ebpf "Profile export"): off by
# default; the secret goes by name, and the runner can read it.
run "profile_export_default_off" {
  command = plan

  assert {
    condition     = !contains(keys(local.ebpf_profiling_env), "JOBVM_EBPF_PROFILE_EXPORT") && length(google_secret_manager_secret_iam_member.runner_profile_export) == 0
    error_message = "The profile export is off by default."
  }
}

run "profile_export_pyroscope" {
  command = plan

  variables {
    ebpf_profile_export = {
      protocol    = "pyroscope"
      endpoint    = "https://profiles.example.net"
      auth_secret = "jobvm-profiles-auth"
    }
  }

  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_PROFILE_EXPORT"] == "pyroscope" && local.ebpf_profiling_env["JOBVM_EBPF_PROFILE_ENDPOINT"] == "https://profiles.example.net"
    error_message = "The controller env has the protocol and the endpoint."
  }
  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_PROFILE_SECRET"] == "projects/jobvm-fake-project/secrets/jobvm-profiles-auth/versions/latest"
    error_message = "The controller env has the secret name, never a value."
  }
  assert {
    condition     = length(google_secret_manager_secret_iam_member.runner_profile_export) == 1 && google_secret_manager_secret_iam_member.runner_profile_export[0].role == "roles/secretmanager.secretAccessor"
    error_message = "The runner service account can read the export secret."
  }
}

run "profile_export_otlp_no_secret" {
  command = plan

  variables {
    ebpf_profile_export = {
      protocol = "otlp"
      endpoint = "http://10.0.0.5:4318"
    }
  }

  assert {
    condition     = local.ebpf_profiling_env["JOBVM_EBPF_PROFILE_EXPORT"] == "otlp" && !contains(keys(local.ebpf_profiling_env), "JOBVM_EBPF_PROFILE_SECRET") && length(google_secret_manager_secret_iam_member.runner_profile_export) == 0
    error_message = "An export without a secret sends no headers and grants nothing."
  }
}

run "profile_export_token_in_url" {
  command = plan

  variables {
    ebpf_profile_export = {
      protocol = "otlp"
      endpoint = "https://user:token@profiles.example.net/?api_key=x"
    }
  }

  expect_failures = [var.ebpf_profile_export]
}

run "profile_export_bad_protocol" {
  command = plan

  variables {
    ebpf_profile_export = {
      protocol = "parca"
      endpoint = "https://profiles.example.net"
    }
  }

  expect_failures = [var.ebpf_profile_export]
}
