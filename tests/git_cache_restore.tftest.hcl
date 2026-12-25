# git_cache_restore_check and git_cache_restore_max_mib (variables.tf,
# main.tf): the controller env of the git cache restore on the VMs. The
# defaults keep the pack check on and the limit at 1024 MiB. An offline
# plan with mock providers: `tofu test` or `terraform test` in terraform/.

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

run "git_cache_restore_defaults" {
  command = plan

  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GIT_CACHE_RESTORE_CHECK"]) == "true"
    error_message = "By default the pack check of the git cache restore is on."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GIT_CACHE_RESTORE_MAX_MIB"]) == "1024"
    error_message = "By default the restore size limit is 1024 MiB."
  }
}

run "git_cache_restore_set" {
  command = plan
  variables {
    git_cache_restore_check   = false
    git_cache_restore_max_mib = 0
  }

  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GIT_CACHE_RESTORE_CHECK"]) == "false"
    error_message = "git_cache_restore_check = false gives JOBVM_GIT_CACHE_RESTORE_CHECK=false."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GIT_CACHE_RESTORE_MAX_MIB"]) == "0"
    error_message = "git_cache_restore_max_mib gives JOBVM_GIT_CACHE_RESTORE_MAX_MIB."
  }
}
