# The default hot pool (pool_default, fleets.tf) and the disk=fast
# settings (disk_fast_iops, disk_fast_mbps, main.tf). An offline plan
# with mock providers: `tofu test` or `terraform test` in terraform/.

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
    condition     = !can(jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).default_pool)
    error_message = "Without pool_default.enabled, the catalog has no default_pool key (an older controller refuses it)."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_DISK_FAST_IOPS"]) == "0" && one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_DISK_FAST_MBPS"]) == "0"
    error_message = "The disk=fast settings go to the controller; 0 is the default (15000 IOPS, 400 MiB/s)."
  }
}

run "on" {
  command = plan
  variables {
    pool_default = {
      enabled  = true
      size     = 2
      timezone = "Europe/Kyiv"
    }
    disk_default   = "fast"
    disk_fast_iops = 8000
    disk_fast_mbps = 250

    disk_default_iops = 3000
    disk_default_mbps = 140
  }

  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).default_pool.size == 2
    error_message = "With pool_default.enabled, the catalog has default_pool with the size."
  }
  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).default_pool.hours == "8-18" && jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).default_pool.spot
    error_message = "The default pool has the default hours 8-18 and spot VMs."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_DISK_DEFAULT_IOPS"]) == "3000" && one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_DISK_DEFAULT_MBPS"]) == "140"
    error_message = "disk_default_iops and disk_default_mbps go to the controller."
  }
  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_DISK_FAST_IOPS"]) == "8000" && one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_DISK_DEFAULT"]) == "fast"
    error_message = "The fast preset and its IOPS go to the controller."
  }
}

run "bad_size" {
  command = plan
  variables {
    pool_default = {
      enabled = true
      size    = 3
    }
  }
  expect_failures = [var.pool_default]
}

run "bad_days" {
  command = plan
  variables {
    pool_default = {
      days = "mon-fri"
    }
  }
  expect_failures = [var.pool_default]
}

run "bad_hours" {
  command = plan
  variables {
    pool_default = {
      hours = "18-8"
    }
  }
  expect_failures = [var.pool_default]
}

# A pool with no mode has no mode key in the catalog (the
# controller then stops a spot pool and suspends an on-demand pool). A
# set mode stays.
run "pool_mode" {
  command = plan
  variables {
    fleets = {
      spot  = { runner = "2cpu-linux-x64", pool = { size = 1, spot = true } }
      fixed = { runner = "2cpu-linux-x64", pool = { size = 1, spot = true, mode = "suspend" } }
    }
  }

  assert {
    condition     = !can(jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).fleets.spot.pool.mode)
    error_message = "A pool with no mode has no mode key in the catalog."
  }
  assert {
    condition     = jsondecode(one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_CATALOG"])).fleets.fixed.pool.mode == "suspend"
    error_message = "A set pool mode goes to the catalog."
  }
}

# The controller does not start with a throughput outside IOPS / 256 to
# IOPS / 4. The plan must refuse it before the deploy.
run "default_throughput_above_iops" {
  command = plan
  variables {
    disk_default_mbps = 800 # 0 IOPS means 3000: at most 750 MiB/s
  }
  expect_failures = [var.disk_default_mbps]
}

run "default_throughput_below_iops" {
  command = plan
  variables {
    disk_default_iops = 100000 # 0 MiB/s means 140: at least 391 MiB/s
  }
  expect_failures = [var.disk_default_mbps]
}

run "default_iops_below_baseline" {
  command = plan
  variables {
    disk_default_iops = 2000
  }
  expect_failures = [var.disk_default_iops]
}
