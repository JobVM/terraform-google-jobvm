# The rules of github_host and runner_download_url.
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
}

run "github_host_default" {
  command = plan
}

run "github_host_ghes" {
  command = plan
  variables {
    github_host         = "ghe.example.com"
    runner_download_url = "https://mirror.example/actions-runner"
  }
}

run "github_host_ghecom" {
  command = plan
  variables {
    github_host = "octocorp.ghe.com"
  }
}

run "github_host_url_refused" {
  command = plan
  variables {
    github_host = "https://ghe.example.com/"
  }
  expect_failures = [var.github_host]
}

run "github_host_api_refused" {
  command = plan
  variables {
    github_host = "api.github.com"
  }
  expect_failures = [var.github_host]
}

run "runner_download_url_query_refused" {
  command = plan
  variables {
    runner_download_url = "https://mirror.example/runner?x=1"
  }
  expect_failures = [var.runner_download_url]
}
