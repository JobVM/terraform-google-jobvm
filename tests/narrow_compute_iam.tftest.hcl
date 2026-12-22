# Narrow Compute IAM of the controller (narrow_compute_iam.tf,
# https://jobvm.dev/docs/security, "Narrow Compute IAM"). An offline plan with mock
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

run "default_narrow" {
  command = plan

  assert {
    condition     = !contains(keys(google_project_iam_member.controller), "roles/compute.instanceAdmin.v1")
    error_message = "By default (narrow_compute_iam = true), the controller has no roles/compute.instanceAdmin.v1."
  }
  assert {
    condition     = length(google_project_iam_custom_role.controller_compute) == 1 && length(google_project_iam_member.controller_compute_named) == 1
    error_message = "By default, Terraform makes the two custom Compute roles and binds them."
  }
}

run "instance_admin" {
  command = plan

  variables {
    narrow_compute_iam = false
  }

  assert {
    condition     = contains(keys(google_project_iam_member.controller), "roles/compute.instanceAdmin.v1")
    error_message = "With narrow_compute_iam = false, the controller has roles/compute.instanceAdmin.v1."
  }
  assert {
    condition     = length(google_project_iam_custom_role.controller_compute) == 0 && length(google_project_iam_member.controller_compute_named) == 0
    error_message = "With narrow_compute_iam = false, Terraform makes no custom Compute role."
  }
}

run "narrow" {
  command = plan

  variables {
    name               = "ci-x"
    narrow_compute_iam = true
  }

  assert {
    condition     = !contains(keys(google_project_iam_member.controller), "roles/compute.instanceAdmin.v1")
    error_message = "With narrow_compute_iam, the controller has no roles/compute.instanceAdmin.v1."
  }
  assert {
    condition     = google_project_iam_custom_role.controller_compute[0].role_id == "ci_x_controller_compute" && google_project_iam_custom_role.controller_compute_named[0].role_id == "ci_x_controller_compute_named"
    error_message = "The doctor finds the custom roles by the suffixes _controller_compute and _controller_compute_named."
  }
  assert {
    condition     = length([for p in google_project_iam_custom_role.controller_compute[0].permissions : p if can(regex("[.](create|delete|set[A-Z].*|update|start|stop|suspend|resume|reset|attachDisk|detachDisk)$", p))]) == 0
    error_message = "The role without a condition has no permission that changes a resource."
  }
  assert {
    condition     = strcontains(google_project_iam_member.controller_compute_named[0].condition[0].expression, "resource.name.extract(\"/instances/{name}\").startsWith(\"ci-x-\")")
    error_message = "The condition allows the instances with the install prefix."
  }
  assert {
    condition     = length(setintersection(google_project_iam_custom_role.controller_compute[0].permissions, google_project_iam_custom_role.controller_compute_named[0].permissions)) == 0
    error_message = "A permission is in one of the two roles only."
  }
}
