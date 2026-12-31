# The validation of the variables in variables.tf (part 2: strategy, sizes and durations). Each variable has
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

run "spot_strategy_accept_1" {
  command = plan
  variables {
    spot_strategy = "spot-only"
  }
}

run "spot_strategy_accept_2" {
  command = plan
  variables {
    spot_strategy = "price-capacity"
  }
}

run "spot_strategy_reject_1" {
  command = plan
  variables {
    spot_strategy = "spot-last"
  }
  expect_failures = [var.spot_strategy]
}

run "pool_policy_accept_1" {
  command = plan
  variables {
    pool_policy = "predictive"
  }
}

run "pool_policy_reject_1" {
  command = plan
  variables {
    pool_policy = "dynamic"
  }
  expect_failures = [var.pool_policy]
}

run "optimize_default_accept_1" {
  command = plan
  variables {
    optimize_default = "cost"
  }
}

run "optimize_default_accept_2" {
  command = plan
  variables {
    optimize_default = "balanced"
  }
}

run "optimize_default_reject_1" {
  command = plan
  variables {
    optimize_default = "cheap"
  }
  expect_failures = [var.optimize_default]
}

run "cpu_auto_max_accept_1" {
  command = plan
  variables {
    cpu_auto_max = 16
  }
}

run "cpu_auto_max_accept_2" {
  command = plan
  variables {
    cpu_auto_max = 416
  }
}

run "cpu_auto_max_reject_1" {
  command = plan
  variables {
    cpu_auto_max = -1
  }
  expect_failures = [var.cpu_auto_max]
}

run "cpu_auto_max_reject_2" {
  command = plan
  variables {
    cpu_auto_max = 417
  }
  expect_failures = [var.cpu_auto_max]
}

run "cpu_auto_max_reject_3" {
  command = plan
  variables {
    cpu_auto_max = 2.5
  }
  expect_failures = [var.cpu_auto_max]
}

run "nat_ip_count_accept_1" {
  command = plan
  variables {
    nat_ip_count = 2
  }
}

run "nat_ip_count_reject_1" {
  command = plan
  variables {
    nat_ip_count = -1
  }
  expect_failures = [var.nat_ip_count]
}

run "nat_ip_count_reject_2" {
  command = plan
  variables {
    nat_ip_count = 1.5
  }
  expect_failures = [var.nat_ip_count]
}

run "git_cache_max_mib_accept_1" {
  command = plan
  variables {
    git_cache_max_mib = 1
  }
}

run "git_cache_max_mib_accept_2" {
  command = plan
  variables {
    git_cache_max_mib = 65536
  }
}

run "git_cache_max_mib_reject_1" {
  command = plan
  variables {
    git_cache_max_mib = 0
  }
  expect_failures = [var.git_cache_max_mib]
}

run "git_cache_max_mib_reject_2" {
  command = plan
  variables {
    git_cache_max_mib = 65537
  }
  expect_failures = [var.git_cache_max_mib]
}

run "git_cache_restore_max_mib_accept_1" {
  command = plan
  variables {
    git_cache_restore_max_mib = 0
  }
}

run "git_cache_restore_max_mib_accept_2" {
  command = plan
  variables {
    git_cache_restore_max_mib = 65536
  }
}

run "git_cache_restore_max_mib_reject_1" {
  command = plan
  variables {
    git_cache_restore_max_mib = -1
  }
  expect_failures = [var.git_cache_restore_max_mib]
}

run "git_cache_restore_max_mib_reject_2" {
  command = plan
  variables {
    git_cache_restore_max_mib = 65537
  }
  expect_failures = [var.git_cache_restore_max_mib]
}

run "git_cache_restore_max_mib_reject_3" {
  command = plan
  variables {
    git_cache_restore_max_mib = 1.5
  }
  expect_failures = [var.git_cache_restore_max_mib]
}

run "build_caches_accept_1" {
  command = plan
  variables {
    build_caches = ["go", "ccache"]
  }
}

run "build_caches_accept_2" {
  command = plan
  variables {
    build_caches = []
  }
}

run "build_caches_reject_1" {
  command = plan
  variables {
    build_caches = ["maven"]
  }
  expect_failures = [var.build_caches]
}

run "sticky_max_saves_accept_1" {
  command = plan
  variables {
    sticky_max_saves = 0
  }
}

run "sticky_max_saves_accept_2" {
  command = plan
  variables {
    sticky_max_saves = 5
  }
}

run "sticky_max_saves_reject_1" {
  command = plan
  variables {
    sticky_max_saves = -1
  }
  expect_failures = [var.sticky_max_saves]
}

run "sticky_max_saves_reject_2" {
  command = plan
  variables {
    sticky_max_saves = 0.5
  }
  expect_failures = [var.sticky_max_saves]
}

run "idle_limit_accept_1" {
  command = plan
  variables {
    idle_limit = "5m"
  }
}

run "idle_limit_accept_2" {
  command = plan
  variables {
    idle_limit = "1h30m"
  }
}

run "idle_limit_reject_1" {
  command = plan
  variables {
    idle_limit = "4m"
  }
  expect_failures = [var.idle_limit]
}

run "idle_limit_reject_2" {
  command = plan
  variables {
    idle_limit = "15"
  }
  expect_failures = [var.idle_limit]
}

run "idle_limit_reject_3" {
  command = plan
  variables {
    idle_limit = "1d"
  }
  expect_failures = [var.idle_limit]
}

run "free_runner_stop_after_accept_1" {
  command = plan
  variables {
    free_runner_stop_after = "0"
  }
}

run "free_runner_stop_after_accept_2" {
  command = plan
  variables {
    free_runner_stop_after = "90s"
  }
}

run "free_runner_stop_after_accept_3" {
  command = plan
  variables {
    free_runner_stop_after = "9m"
  }
}

run "free_runner_stop_after_reject_1" {
  command = plan
  variables {
    free_runner_stop_after = "10m"
  }
  expect_failures = [var.free_runner_stop_after]
}

run "free_runner_stop_after_reject_2" {
  command = plan
  variables {
    free_runner_stop_after = "2h"
  }
  expect_failures = [var.free_runner_stop_after]
}

run "swap_new_runner_delay_accept_1" {
  command = plan
  variables {
    swap_new_runner_delay = "20s"
  }
}

run "swap_new_runner_delay_accept_2" {
  command = plan
  variables {
    swap_new_runner_delay = "1m"
  }
}

run "swap_new_runner_delay_reject_1" {
  command = plan
  variables {
    swap_new_runner_delay = "61s"
  }
  expect_failures = [var.swap_new_runner_delay]
}

run "swap_new_runner_delay_reject_2" {
  command = plan
  variables {
    swap_new_runner_delay = "1h"
  }
  expect_failures = [var.swap_new_runner_delay]
}
