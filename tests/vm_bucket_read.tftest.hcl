# Threat model: the runner, GitLab runner and
# repository service accounts read only the bundle prefixes jobvm-cache/
# and jobvm-otelcol/ of the artifacts bucket, never state/. An offline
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
  repo_service_accounts = {
    "octo-org/web" = "web-jobs@jobvm-fake-project.iam.gserviceaccount.com"
  }
  gitlab = {
    token_secret_id   = "jobvm-gitlab-token"
    webhook_secret_id = "jobvm-gitlab-webhook"
    projects          = ["acme/web"]
  }
}

run "vm_reads_bundles_only" {
  # apply, not plan: Terraform gives the mock values only after an apply
  # (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply

  assert {
    condition     = local.bundles_condition == "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.artifacts.name}/objects/jobvm-cache/\") || resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.artifacts.name}/objects/jobvm-otelcol/\")"
    error_message = "The bundle condition names only jobvm-cache/ and jobvm-otelcol/."
  }
  assert {
    condition     = !strcontains(local.bundles_condition, "objects/state/")
    error_message = "The bundle condition must not name state/."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.runner_artifacts[0].condition) == 1 && google_storage_bucket_iam_member.runner_artifacts[0].condition[0].expression == local.bundles_condition
    error_message = "The runner account reads only the bundle prefixes of the artifacts bucket."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.gitlab_runner_artifacts[0].condition) == 1 && google_storage_bucket_iam_member.gitlab_runner_artifacts[0].condition[0].expression == local.bundles_condition
    error_message = "The GitLab runner account reads only the bundle prefixes of the artifacts bucket."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.repo_sa_artifacts) == 1 && alltrue([for m in google_storage_bucket_iam_member.repo_sa_artifacts : length(m.condition) == 1 && m.condition[0].expression == local.bundles_condition])
    error_message = "Each repository account reads only the bundle prefixes of the artifacts bucket."
  }
  assert {
    condition     = strcontains(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CACHE_BUNDLE"]), "/jobvm-cache/")
    error_message = "The cache bundle of the VMs is under jobvm-cache/, so the condition covers it."
  }
}

run "collector_bundle_covered" {
  command = plan

  variables {
    enable_cache = false
    vm_telemetry = "gcp"
    vm_collector = "jobvm"
  }

  assert {
    condition     = startswith(local.otelcol_bundle, "gs://${google_storage_bucket.artifacts.name}/jobvm-otelcol/")
    error_message = "The collector bundle of the VMs is under jobvm-otelcol/, so the condition covers it."
  }
  assert {
    condition     = google_storage_bucket_iam_member.runner_artifacts[0].condition[0].expression == local.bundles_condition
    error_message = "With the collector only, the runner read has the bundle condition too."
  }
}
