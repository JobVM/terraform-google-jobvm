# The launch defaults of release.tf: the public controller image, the
# runner image fallback and the bundle copy. An offline plan with mock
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

# The release folder has no runner-images.json (the default mock).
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
  # A module release has this default (scripts/module-release.sh).
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
}

run "defaults_no_public_images" {
  command = plan

  assert {
    condition     = local.controller_image == "ghcr.io/jobvm/controller@sha256:1111111111111111111111111111111111111111111111111111111111111111"
    error_message = "The default controller image is the public ghcr.io image of the module release, pinned by digest."
  }
  assert {
    condition     = local.image_x64 == "projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-amd64" && local.image_arm64 == "projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-arm64"
    error_message = "Without runner-images.json in the release, the runner images are stock Ubuntu."
  }
  assert {
    condition     = data.http.release_runner_images[0].url == "https://github.com/jobvm/terraform-google-jobvm/releases/download/v${var.jobvm_version}/runner-images.json"
    error_message = "The probe reads the release asset runner-images.json of the tag vVERSION."
  }
  assert {
    condition     = length(google_artifact_registry_repository.controller_images) == 0
    error_message = "No proxy repository by default."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.controller_bundles) == 1 && length(google_storage_bucket_iam_member.controller_bundles_create) == 1
    error_message = "With release_base_url, the controller may create the bundle objects."
  }
  assert {
    condition     = google_storage_bucket_iam_member.controller_bundles[0].role == "roles/storage.objectViewer" && google_storage_bucket_iam_member.controller_bundles_create[0].role == "roles/storage.objectCreator"
    error_message = "The bundle copy gets get and create only: no delete, no overwrite."
  }
}

run "public_images" {
  command = plan
  # Each provider of the module, also google-beta: a provider that is
  # not in this list is a real provider, and it needs GCP credentials.
  providers = {
    google      = google
    google-beta = google-beta
    random      = random
    time        = time
    http        = http.published
  }

  variables {
    region = "europe-west4"
  }

  assert {
    condition     = local.image_x64 == "projects/jobvm-public/global/images/family/jobvm-runner-ubuntu-2404" && local.image_arm64 == "projects/jobvm-public/global/images/family/jobvm-runner-ubuntu-2404-arm64"
    error_message = "With runner-images.json in the release, the runner images are the public JobVM families."
  }
  assert {
    condition     = local.controller_image == "ghcr.io/jobvm/controller@${var.controller_image_digest}"
    error_message = "The region does not change the public image."
  }
}

run "own_values" {
  command = plan

  variables {
    controller_image = "us-central1-docker.pkg.dev/p/jobvm/controller:x"
    image_x64        = "projects/p/global/images/family/a"
    image_arm64      = "projects/p/global/images/family/b"
    release_base_url = ""
  }

  assert {
    condition     = local.controller_image == "us-central1-docker.pkg.dev/p/jobvm/controller:x" && local.image_x64 == "projects/p/global/images/family/a"
    error_message = "Set values win over the defaults."
  }
  assert {
    condition     = length(data.http.release_runner_images) == 0 && length(google_storage_bucket_iam_member.controller_bundles) == 0 && length(google_storage_bucket_iam_member.controller_bundles_create) == 0
    error_message = "With set images and no release_base_url: no probe and no bundle IAM."
  }
}

run "dev_needs_image" {
  command = plan

  variables {
    jobvm_version = "dev"
  }

  expect_failures = [var.controller_image]
}

run "folder_layout" {
  command = plan

  variables {
    release_base_url = "https://mirror.example.com/jobvm/"
  }

  assert {
    condition     = data.http.release_runner_images[0].url == "https://mirror.example.com/jobvm/${var.jobvm_version}/runner-images.json"
    error_message = "A release_base_url that is not a GitHub release is a folder: BASE/VERSION/FILE."
  }
}

run "proxy" {
  command = plan

  variables {
    controller_image_proxy = true
    region                 = "europe-west4"
  }

  assert {
    condition     = google_artifact_registry_repository.controller_images[0].repository_id == "jobvm-images" && google_artifact_registry_repository.controller_images[0].mode == "REMOTE_REPOSITORY"
    error_message = "The proxy is the remote repository NAME-images."
  }
  assert {
    condition     = google_artifact_registry_repository.controller_images[0].remote_repository_config[0].common_repository[0].uri == "https://ghcr.io"
    error_message = "The upstream of the proxy is ghcr.io."
  }
  assert {
    condition     = local.controller_image == "europe-west4-docker.pkg.dev/jobvm-fake-project/jobvm-images/jobvm/controller@${var.controller_image_digest}"
    error_message = "With the proxy, Cloud Run pulls the same digest through the remote repository."
  }
  assert {
    condition     = google_artifact_registry_repository_iam_member.controller_images_run[0].role == "roles/artifactregistry.reader" && google_artifact_registry_repository_iam_member.controller_images_run[0].member == "serviceAccount:service-123456789012@serverless-robot-prod.iam.gserviceaccount.com"
    error_message = "The Cloud Run service agent reads the proxy repository."
  }
}

run "proxy_needs_ghcr" {
  command = plan

  variables {
    controller_image_proxy = true
    controller_image       = "us-central1-docker.pkg.dev/p/jobvm/controller:x"
  }

  expect_failures = [var.controller_image_proxy]
}

run "no_digest_needs_image" {
  command = plan

  variables {
    controller_image_digest = ""
  }

  expect_failures = [var.controller_image_digest]
}

# The bundle hash check (https://jobvm.dev/docs/security, "Bundle hash check"): the
# default auto goes to the controller; a bad value stops the plan.
run "bundle_hash_check_default" {
  command = plan

  assert {
    condition     = one([for e in google_cloud_run_v2_service.run["controller"].template[0].containers[0].env : e.value if e.name == "JOBVM_BUNDLE_HASH_CHECK"]) == "auto"
    error_message = "The controller gets JOBVM_BUNDLE_HASH_CHECK = auto by default."
  }
}

run "bundle_hash_check_bad" {
  command = plan

  variables {
    bundle_hash_check = "strict"
  }

  expect_failures = [var.bundle_hash_check]
}

# The gateway eBPF binary: with the plugin on the NAT VMs, the controller
# gets the object path, and its copy may create objects under jobvm-ebpf/.
# The runner identities still read only the cache and collector bundles.
run "gateway_ebpf_copy" {
  # apply, not plan: Terraform gives the mock bucket name only after an
  # apply (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply

  variables {
    egress = "self_nat"
  }

  assert {
    condition     = length(local.gateway_ebpf_env) == 1 && local.gateway_ebpf_env["JOBVM_GATEWAY_EBPF_BINARY"] == "gs://${google_storage_bucket.artifacts.name}/jobvm-ebpf/${var.jobvm_version}/jobvm-ebpf-linux-amd64"
    error_message = "With gateway_ebpf on, the controller gets the binary object of jobvm_version."
  }
  assert {
    condition     = strcontains(google_storage_bucket_iam_member.controller_bundles_create[0].condition[0].expression, "/objects/jobvm-ebpf/\")") && strcontains(google_storage_bucket_iam_member.controller_bundles[0].condition[0].expression, "/objects/jobvm-ebpf/\")")
    error_message = "The controller copy may read and create objects under jobvm-ebpf/."
  }
  assert {
    condition     = !strcontains(local.bundles_condition, "jobvm-ebpf")
    error_message = "The runner identities do not read jobvm-ebpf/."
  }
}

run "gateway_ebpf_no_copy" {
  command = plan

  variables {
    egress               = "self_nat"
    gateway_ebpf_version = "0.0.1-test"
  }

  assert {
    condition     = length(local.gateway_ebpf_env) == 0
    error_message = "A gateway_ebpf_version that is not jobvm_version gets no copy: the controller manifest has only its own version."
  }
}

run "gateway_ebpf_off" {
  command = plan

  variables {
    egress       = "self_nat"
    gateway_ebpf = false
  }

  assert {
    condition     = length(local.gateway_ebpf_env) == 0
    error_message = "With gateway_ebpf = false, the controller copies no binary."
  }
}
