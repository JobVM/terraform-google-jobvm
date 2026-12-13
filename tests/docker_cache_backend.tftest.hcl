# docker_layer_cache_backend (docker_cache.tf): "gha" (the default),
# "registry" or "gate". "gate" needs docker_layer_cache_gate, and
# "registry" and "gate" need docker_layer_cache. An offline plan with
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
  project_id              = "jobvm-fake-project"
  allowed_owners          = ["octo-org"]
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
}

run "backend_default_gha" {
  command = plan
  assert {
    condition     = var.docker_layer_cache_backend == "gha" && var.docker_layer_cache_auto
    error_message = "the default must be the automatic cache with the backend gha"
  }
  assert {
    condition     = local.docker_cache_auto
    error_message = "the automatic cache must be on with the defaults (enable_cache = true)"
  }
}

run "backend_gha_needs_cache" {
  command = plan
  variables {
    enable_cache = false
  }
  assert {
    condition     = !local.docker_cache_auto
    error_message = "gha without the cache server must turn the automatic cache off"
  }
}

run "backend_registry" {
  command = plan
  variables {
    docker_layer_cache_backend = "registry"
  }
}

run "backend_unknown_refused" {
  command = plan
  variables {
    docker_layer_cache_backend = "s3"
  }
  expect_failures = [var.docker_layer_cache_backend]
}

run "backend_gate_needs_gate" {
  command = plan
  variables {
    docker_layer_cache_backend = "gate"
  }
  expect_failures = [var.docker_layer_cache_backend]
}

run "backend_registry_needs_repository" {
  command = plan
  variables {
    docker_layer_cache_backend = "registry"
    docker_layer_cache         = false
  }
  expect_failures = [var.docker_layer_cache_backend]
}
