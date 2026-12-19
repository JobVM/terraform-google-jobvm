# The validation of the variables in variables.tf (part 1: install, cache and isolation). Each variable has
# accept runs with a valid value and reject runs with an invalid value.
# A reject run must fail on the variable. An offline plan with mock
# providers: `tofu test` or `terraform test` in terraform/.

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

run "setup_page_accept_1" {
  command = plan
  variables {
    setup_page = "on"
  }
}

run "setup_page_accept_2" {
  command = plan
  variables {
    setup_page = "off"
  }
}

run "setup_page_reject_1" {
  command = plan
  variables {
    setup_page = "maybe"
  }
  expect_failures = [var.setup_page]
}

run "setup_page_reject_2" {
  command = plan
  variables {
    setup_page = ""
  }
  expect_failures = [var.setup_page]
}

run "runner_scope_accept_1" {
  command = plan
  variables {
    runner_scope = "repo"
  }
}

run "runner_scope_accept_2" {
  command = plan
  variables {
    runner_scope = "org"
  }
}

run "runner_scope_reject_1" {
  command = plan
  variables {
    runner_scope = "user"
  }
  expect_failures = [var.runner_scope]
}

run "runner_group_id_accept_1" {
  command = plan
  variables {
    runner_group_id = 2
  }
}

run "runner_group_id_reject_1" {
  command = plan
  variables {
    runner_group_id = 0
  }
  expect_failures = [var.runner_group_id]
}

run "runner_group_id_reject_2" {
  command = plan
  variables {
    runner_group_id = 1.5
  }
  expect_failures = [var.runner_group_id]
}

run "cache_mode_accept_1" {
  command = plan
  variables {
    cache_mode = "opt-in"
  }
}

run "cache_mode_reject_1" {
  command = plan
  variables {
    cache_mode = "always"
  }
  expect_failures = [var.cache_mode]
}

run "default_isolation_accept_1" {
  command = plan
  variables {
    default_isolation = "strict"
  }
}

run "default_isolation_reject_1" {
  command = plan
  variables {
    default_isolation = "loose"
  }
  expect_failures = [var.default_isolation]
}

run "strict_egress_accept_1" {
  command = plan
  variables {
    strict_egress = "allowlist"
  }
}

run "strict_egress_reject_1" {
  command = plan
  variables {
    strict_egress = "closed"
  }
  expect_failures = [var.strict_egress]
}

run "strict_egress_allow_accept_1" {
  command = plan
  variables {
    strict_egress_allow = ["pypi.org", "*.docker.io", "example.com:8443"]
  }
}

run "strict_egress_allow_reject_1" {
  command = plan
  variables {
    strict_egress_allow = ["https://pypi.org"]
  }
  expect_failures = [var.strict_egress_allow]
}

run "strict_egress_allow_reject_2" {
  command = plan
  variables {
    strict_egress_allow = ["bad host"]
  }
  expect_failures = [var.strict_egress_allow]
}
