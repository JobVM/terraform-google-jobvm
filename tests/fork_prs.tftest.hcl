# fork_prs (variables.tf, main.tf): the opt-in for fork pull requests of
# public repositories. Default off. An offline plan with mock providers:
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

run "default_off" {
  command = plan

  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_FORK_PRS"]) == "false"
    error_message = "By default, fork_prs is false: a fork pull request stays refused."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_FORK_PRS_REPOS"]) == ""
    error_message = "By default, fork_prs_repos is empty."
  }
}

run "on_with_a_listed_repository" {
  command = plan
  variables {
    allowed_public_repos = ["octo-org/web"]
    fork_prs             = true
    fork_prs_repos       = ["Octo-Org/web"]
    fork_max_vcpus       = 2
    fork_egress_allow    = ["pypi.org"]
  }

  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_FORK_PRS"]) == "true"
    error_message = "fork_prs = true reaches the controller."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_FORK_MAX_VCPUS"]) == "2"
    error_message = "fork_max_vcpus reaches the controller."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_FORK_EGRESS_ALLOW"]) == "pypi.org"
    error_message = "fork_egress_allow reaches the controller."
  }
}

run "on_with_star" {
  command = plan
  variables {
    allowed_public_repos = ["octo-org/web"]
    fork_prs             = true
    fork_prs_repos       = ["*"]
  }
}

run "on_without_repositories_is_refused" {
  command = plan
  variables {
    fork_prs = true
  }
  expect_failures = [var.fork_prs]
}

run "on_with_a_repository_that_is_not_public_allowed_is_refused" {
  command = plan
  variables {
    allowed_public_repos = ["octo-org/other"]
    fork_prs             = true
    fork_prs_repos       = ["octo-org/web"]
  }
  expect_failures = [var.fork_prs]
}

run "on_without_the_keyless_cache_is_refused" {
  command = plan
  variables {
    allowed_public_repos = ["octo-org/web"]
    fork_prs             = true
    fork_prs_repos       = ["octo-org/web"]
    cache_keyless        = false
  }
  expect_failures = [var.fork_prs]
}

run "bad_limit_is_refused" {
  command = plan
  variables {
    fork_max_concurrent = 0
  }
  expect_failures = [var.fork_max_concurrent]
}
