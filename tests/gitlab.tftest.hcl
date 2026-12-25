# The GitLab intake (gitlab.tf), preview: off by default with no change;
# on, the controller env, the secret refs, the secret IAM and the
# Scheduler job of the repair poll. An offline plan with mock providers:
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

run "off_by_default" {
  command = plan

  assert {
    condition     = length(google_cloud_scheduler_job.gitlab_poll) == 0 && length(google_secret_manager_secret_iam_member.gitlab) == 0
    error_message = "Without gitlab, there is no GitLab poll job and no GitLab secret IAM."
  }
  assert {
    condition     = length(google_project_iam_member.gitlab_tokens) == 0 && length(google_project_iam_member.gitlab_token_create) == 0 && length(google_project_iam_custom_role.gitlab_tokens) == 0
    error_message = "Without gitlab, there is no token secret role."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if startswith(e.name, "JOBVM_GITLAB")]) == 0
    error_message = "Without gitlab, the controller has no JOBVM_GITLAB env."
  }
  assert {
    condition     = length(google_cloud_scheduler_job.gitlab_maintain) == 0 && length(google_storage_bucket_iam_member.gitlab_cache) == 0 && length(google_service_account_iam_member.gitlab_cache_sign) == 0 && length(google_project_iam_custom_role.gitlab_cache_sign) == 0
    error_message = "Without gitlab, there is no maintain job and no GitLab cache IAM."
  }
  assert {
    condition     = length(google_service_account.gitlab_runner) == 0 && length(google_service_account_iam_member.controller_uses_gitlab_runner) == 0 && length(google_project_iam_member.gitlab_runner) == 0
    error_message = "Without gitlab, there is no GitLab runner service account."
  }
}

# rotate_days = 0 turns the token rotation off: with prune off, there is
# no maintain job. The doctor check gitlab.rotation then warns when
# launch is on.
run "rotation_off" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      launch          = true
      rotate_days     = 0
    }
  }

  assert {
    condition     = length(google_cloud_scheduler_job.gitlab_maintain) == 0
    error_message = "With prune off and rotate_days 0, there is no maintain job."
  }
  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).rotate_days == 0
    error_message = "rotate_days 0 goes to JOBVM_GITLAB."
  }
}

run "on_with_webhook" {
  command = plan

  variables {
    gitlab = {
      token_secret_id   = "jobvm-gitlab-token"
      webhook_secret_id = "jobvm-gitlab-webhook"
      projects          = ["acme/web"]
      groups            = ["tools"]
    }
  }

  assert {
    condition     = google_cloud_scheduler_job.gitlab_poll[0].http_target[0].uri == "https://jobvm-controller-123456789012.us-central1.run.app/tasks/gitlab-poll"
    error_message = "The repair poll calls /tasks/gitlab-poll on the controller."
  }
  assert {
    condition     = google_cloud_scheduler_job.gitlab_poll[0].schedule == "*/5 * * * *"
    error_message = "The default poll schedule is every 5 minutes."
  }
  assert {
    condition     = length(google_secret_manager_secret_iam_member.gitlab) == 2 && contains(keys(google_secret_manager_secret_iam_member.gitlab), "jobvm-gitlab-token") && contains(keys(google_secret_manager_secret_iam_member.gitlab), "jobvm-gitlab-webhook")
    error_message = "The controller can read both GitLab secrets."
  }
  assert {
    condition = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])) == {
      url          = "https://gitlab.com", projects = ["acme/web"], groups = ["tools"], unprotected_runners = false,
      launch       = false, wait_timeout_s = 120, install = "jobvm", install_id = "13316f14", token_secret_prefix = "jobvm_gitlab-runner-",
      cache_bucket = "", prune = "off", rotate_days = 7, spot_retry = false
    }
    error_message = "JOBVM_GITLAB has the url, the projects, the groups, the install name, the install ID and the token secret prefix."
  }
  assert {
    condition     = can(regex("^[0-9a-f]{8}$", jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).install_id))
    error_message = "install_id is 8 hex characters: a hash of the project ID and the name, not the project ID (review 2026-11-28 afternoon, finding 9)."
  }
  assert {
    condition     = google_project_iam_custom_role.gitlab_token_create[0].permissions == toset(["secretmanager.secrets.create"])
    error_message = "The create role has only secretmanager.secrets.create."
  }
  assert {
    condition     = google_project_iam_member.gitlab_tokens[0].condition[0].expression == "resource.name.startsWith(\"projects/123456789012/secrets/jobvm_gitlab-runner-\")"
    error_message = "The read, write and delete role of the token secrets has a condition on the name prefix."
  }
  assert {
    condition     = !contains(tolist(google_project_iam_custom_role.gitlab_tokens[0].permissions), "secretmanager.secrets.create") && !contains(tolist(google_project_iam_custom_role.gitlab_tokens[0].permissions), "secretmanager.secrets.list")
    error_message = "The token secrets role has no create and no list permission."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value_source[0].secret_key_ref[0].secret if e.name == "JOBVM_GITLAB_TOKEN"]) == "jobvm-gitlab-token"
    error_message = "JOBVM_GITLAB_TOKEN comes from the token secret."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_GITLAB_WEBHOOK_SECRET"]) == 1
    error_message = "JOBVM_GITLAB_WEBHOOK_SECRET is set with webhook_secret_id."
  }
  assert {
    condition     = length(google_cloud_scheduler_job.gitlab_maintain) == 1
    error_message = "The default rotate_days is 7, so the maintain job exists."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.gitlab_cache) == 0 && length(google_service_account_iam_member.gitlab_cache_sign) == 0
    error_message = "Without cache_bucket, the runner service account gets no GitLab cache rights."
  }
  assert {
    condition     = google_service_account.gitlab_runner[0].account_id == "jobvm-gitlab-runner" && google_service_account_iam_member.controller_uses_gitlab_runner[0].role == "roles/iam.serviceAccountUser"
    error_message = "With gitlab, the module makes NAME-gitlab-runner, and the controller can attach it to the VMs."
  }
  assert {
    condition     = toset(keys(google_project_iam_member.gitlab_runner)) == toset(["roles/logging.logWriter", "roles/monitoring.metricWriter", "roles/telemetry.tracesWriter"])
    error_message = "The GitLab runner service account has the logs, metrics and traces roles of the agent only (vm_telemetry gcp)."
  }
  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_GITLAB_RUNNER_SA"]) == 1
    error_message = "The controller env has JOBVM_GITLAB_RUNNER_SA."
  }
}

run "cache_bucket" {
  # apply, not plan: Terraform gives the mock values only after an apply
  # (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply

  # Two different accounts: the mock gives each account the same email.
  override_resource {
    target = google_service_account.runner
    values = {
      name  = "projects/jobvm-fake-project/serviceAccounts/jobvm-runner@jobvm-fake-project.iam.gserviceaccount.com"
      email = "jobvm-runner@jobvm-fake-project.iam.gserviceaccount.com"
    }
  }
  override_resource {
    target = google_service_account.gitlab_runner
    values = {
      name  = "projects/jobvm-fake-project/serviceAccounts/jobvm-gitlab-runner@jobvm-fake-project.iam.gserviceaccount.com"
      email = "jobvm-gitlab-runner@jobvm-fake-project.iam.gserviceaccount.com"
    }
  }

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      cache_bucket    = "acme-gitlab-cache"
    }
  }

  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).cache_bucket == "acme-gitlab-cache"
    error_message = "cache_bucket goes to the JSON key cache_bucket of JOBVM_GITLAB."
  }
  assert {
    condition     = google_project_iam_custom_role.gitlab_cache_sign[0].permissions == toset(["iam.serviceAccounts.signBlob"])
    error_message = "The cache sign role has only iam.serviceAccounts.signBlob."
  }
  assert {
    condition     = google_service_account_iam_member.gitlab_cache_sign[0].service_account_id == "projects/jobvm-fake-project/serviceAccounts/jobvm-gitlab-runner@jobvm-fake-project.iam.gserviceaccount.com" && google_service_account_iam_member.gitlab_cache_sign[0].member == "serviceAccount:jobvm-gitlab-runner@jobvm-fake-project.iam.gserviceaccount.com"
    error_message = "The GitLab runner service account can sign as itself only (a binding on its own service account)."
  }
  assert {
    condition     = google_storage_bucket_iam_member.gitlab_cache[0].bucket == "acme-gitlab-cache" && google_storage_bucket_iam_member.gitlab_cache[0].role == "roles/storage.objectUser" && google_storage_bucket_iam_member.gitlab_cache[0].member == "serviceAccount:jobvm-gitlab-runner@jobvm-fake-project.iam.gserviceaccount.com"
    error_message = "The GitLab runner service account has object rights on the GitLab cache bucket only."
  }
  assert {
    condition     = length([for b in google_storage_bucket_iam_member.gitlab_cache : b if b.member == "serviceAccount:jobvm-runner@jobvm-fake-project.iam.gserviceaccount.com"]) == 0 && length([for b in google_service_account_iam_member.gitlab_cache_sign : b if b.member == "serviceAccount:jobvm-runner@jobvm-fake-project.iam.gserviceaccount.com"]) == 0
    error_message = "The runner service account of the GitHub VMs has no GitLab cache right (review 2026-11-28 afternoon, finding 8)."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB_RUNNER_SA"]) == "jobvm-gitlab-runner@jobvm-fake-project.iam.gserviceaccount.com" && one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_RUNNER_SA"]) == "jobvm-runner@jobvm-fake-project.iam.gserviceaccount.com"
    error_message = "The controller launches the GitLab VMs with JOBVM_GITLAB_RUNNER_SA and the GitHub VMs with JOBVM_RUNNER_SA."
  }
  assert {
    condition     = contains(keys(google_project_service.apis), "iamcredentials.googleapis.com")
    error_message = "The GitLab cache needs the IAM Credentials API (signBlob)."
  }
}

run "maintain_job" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      prune           = "delete"
      rotate_days     = 30
      spot_retry      = true
    }
  }

  assert {
    condition     = google_cloud_scheduler_job.gitlab_maintain[0].http_target[0].uri == "https://jobvm-controller-123456789012.us-central1.run.app/tasks/gitlab-maintain"
    error_message = "The maintain job calls /tasks/gitlab-maintain on the controller."
  }
  assert {
    condition     = google_cloud_scheduler_job.gitlab_maintain[0].schedule == "23 * * * *"
    error_message = "The default maintain schedule is once each hour."
  }
  assert {
    condition = (jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).prune == "delete" &&
      jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).rotate_days == 30 &&
    jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).spot_retry == true)
    error_message = "prune, rotate_days and spot_retry go to JOBVM_GITLAB."
  }
}

run "bad_prune_refused" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      prune           = "yes"
    }
  }

  expect_failures = [var.gitlab]
}

run "bad_cache_bucket_refused" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      cache_bucket    = "Bad_Bucket!"
    }
  }

  expect_failures = [var.gitlab]
}

run "on_poll_only" {
  command = plan

  variables {
    gitlab = {
      url             = "https://gitlab.example.com/"
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["42"]
    }
  }

  assert {
    condition     = length([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e if e.name == "JOBVM_GITLAB_WEBHOOK_SECRET"]) == 0
    error_message = "Without webhook_secret_id, there is no webhook secret env."
  }
  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).url == "https://gitlab.example.com"
    error_message = "The url has no trailing slash."
  }
}

run "on_launch" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      launch          = true
      wait_timeout_s  = 300
    }
  }

  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).launch == true
    error_message = "launch = true goes to JOBVM_GITLAB."
  }
  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).wait_timeout_s == 300
    error_message = "wait_timeout_s goes to JOBVM_GITLAB."
  }
}

run "bad_wait_timeout_refused" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      wait_timeout_s  = 5
    }
  }

  expect_failures = [var.gitlab]
}

run "no_projects_refused" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
    }
  }

  expect_failures = [var.gitlab]
}

run "http_url_refused" {
  command = plan

  variables {
    gitlab = {
      url             = "http://gitlab.example.com"
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["a/b"]
    }
  }

  expect_failures = [var.gitlab]
}

run "token_prefix_separator" {
  command = plan

  # The install names "a" and "a-gitlab-runner-b" in one project: the
  # token secret prefix of "a" must not be the start of the prefix of
  # the other install (security review 2026-11-28, finding 7).
  variables {
    name = "a-gitlab-runner-b"
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["a/b"]
    }
  }

  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).token_secret_prefix == "a-gitlab-runner-b_gitlab-runner-"
    error_message = "The token secret prefix is NAME_gitlab-runner-."
  }
  assert {
    condition     = !startswith(jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_GITLAB"])).token_secret_prefix, "a_gitlab-runner-")
    error_message = "The prefix of the install a matches the secrets of another install."
  }
  assert {
    condition     = google_project_iam_member.gitlab_tokens[0].condition[0].expression == "resource.name.startsWith(\"projects/123456789012/secrets/a-gitlab-runner-b_gitlab-runner-\")"
    error_message = "The IAM condition uses the prefix with the separator."
  }
  assert {
    condition     = google_service_account.gitlab_runner[0].account_id == "a-gitlab-runner-b-gl-runner"
    error_message = "A name of 17 characters or more gets the account ID NAME-gl-runner (30 characters at most)."
  }
}

run "warm_pool_forge" {
  command = plan

  variables {
    gitlab = {
      token_secret_id = "jobvm-gitlab-token"
      projects        = ["acme/web"]
      launch          = true
    }
    runner_presets = {
      gl = {
        labels = "cpu=2"
        pool   = { size = 1, forge = "gitlab" }
      }
      gh = {
        labels = "cpu=2"
        pool   = { size = 1 }
      }
    }
    fleets = {
      glf = {
        labels = "cpu=4"
        pool   = { size = 1, forge = "gitlab" }
      }
      ghf = {
        labels = "cpu=4"
        pool   = { size = 1, forge = "github" }
      }
    }
  }

  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).presets.gl.pool.forge == "gitlab" && jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).fleets.glf.pool.forge == "gitlab"
    error_message = "A pool with forge = gitlab writes forge into JOBVM_CATALOG."
  }
  assert {
    condition     = !can(jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).presets.gh.pool.forge) && !can(jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).fleets.ghf.pool.forge)
    error_message = "A pool with null or github forge omits forge from JOBVM_CATALOG."
  }
}

run "warm_pool_bad_forge" {
  command = plan

  variables {
    fleets = {
      bad = {
        labels = "cpu=2"
        pool   = { size = 1, forge = "bitbucket" }
      }
    }
  }

  expect_failures = [var.fleets]
}
