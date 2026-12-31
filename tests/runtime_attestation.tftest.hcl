# The runtime attestation (runtime_attestation.tf): off by default; when on,
# only the controller can sign, and only the controller writes under
# attestations/. An offline run with mock providers: `tofu test` or
# `terraform test` in terraform/.

mock_provider "google-beta" {}

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      name   = "projects/jobvm-fake-project/serviceAccounts/jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      email  = "jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      member = "serviceAccount:jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    }
  }
  mock_resource "google_kms_crypto_key" {
    defaults = {
      id = "projects/jobvm-fake-project/locations/us-central1/keyRings/jobvm-attest-abc/cryptoKeys/runtime-attestation"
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
  # apply, not plan: Terraform gives the mock values only after an apply
  # (OpenTofu also in a plan). No provider is real, so nothing is made.
  command = apply

  assert {
    condition     = length(google_kms_key_ring.attest) == 0 && length(google_kms_crypto_key.attest) == 0 && length(google_kms_crypto_key_iam_member.controller_attest) == 0
    error_message = "runtime_attestation is off by default: no key and no grant."
  }
  assert {
    condition     = length(google_storage_bucket_iam_member.controller_attest_create) == 0 && length(local.runtime_attestation_env) == 0
    error_message = "Off: no create role under attestations/ and no controller env."
  }
  assert {
    condition     = google_storage_bucket_iam_member.controller_profiles_report[0].condition[0].expression == "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.profiles[0].name}/objects/jobs/\") && (resource.name.endsWith(\"/profile.json\") || resource.name.endsWith(\"/cpu.pb.gz\") || resource.name.endsWith(\"/offcpu.pb.gz\"))"
    error_message = "Off: the read condition of the controller has only profile.json and the two pprof files of the flame graph."
  }
  assert {
    condition     = !contains(local.apis, "cloudkms.googleapis.com")
    error_message = "Off: no Cloud KMS API."
  }
}

run "module_key" {
  command = apply

  variables {
    runtime_attestation = true
  }

  assert {
    condition     = google_kms_crypto_key.attest[0].purpose == "ASYMMETRIC_SIGN" && google_kms_crypto_key.attest[0].version_template[0].algorithm == "EC_SIGN_P256_SHA256"
    error_message = "The module makes an EC P-256 signing key."
  }
  assert {
    condition     = local.runtime_attestation_env["JOBVM_ATTEST"] == "true" && local.runtime_attestation_env["JOBVM_ATTEST_KEY"] == "projects/jobvm-fake-project/locations/us-central1/keyRings/jobvm-attest-abc/cryptoKeys/runtime-attestation/cryptoKeyVersions/1"
    error_message = "The controller env names the first key version."
  }
  assert {
    condition     = google_kms_crypto_key_iam_member.controller_attest[0].role == "roles/cloudkms.signerVerifier" && google_kms_crypto_key_iam_member.controller_attest[0].member == "serviceAccount:jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    error_message = "Only the controller service account gets the sign role."
  }
  assert {
    condition     = strcontains(google_storage_bucket_iam_member.controller_attest_create[0].condition[0].expression, "/objects/attestations/\")")
    error_message = "The controller creates objects only under attestations/."
  }
  assert {
    condition     = strcontains(google_storage_bucket_iam_member.controller_profiles_report[0].condition[0].expression, "resource.name.endsWith(\"/exec.jsonl.gz\")") && strcontains(google_storage_bucket_iam_member.controller_profiles_report[0].condition[0].expression, "resource.name.endsWith(\"/subjects.txt\")")
    error_message = "The controller reads the files of the statement."
  }
  assert {
    condition     = length(google_storage_bucket.profiles[0].lifecycle_rule) == 2
    error_message = "The attestations have their own lifecycle rule."
  }
  assert {
    condition     = contains(local.apis, "cloudkms.googleapis.com")
    error_message = "The module key needs the Cloud KMS API."
  }
  assert {
    condition     = output.runtime_attestation_key == local.runtime_attestation_env["JOBVM_ATTEST_KEY"]
    error_message = "The output names the key version."
  }
}

run "customer_key" {
  command = plan

  variables {
    runtime_attestation         = true
    runtime_attestation_kms_key = "projects/sec-proj/locations/europe-west1/keyRings/sec/cryptoKeys/ci-attest/cryptoKeyVersions/3"
  }

  assert {
    condition     = length(google_kms_key_ring.attest) == 0 && length(google_kms_crypto_key.attest) == 0
    error_message = "A key of the customer: the module makes no key."
  }
  assert {
    condition     = google_kms_crypto_key_iam_member.controller_attest[0].crypto_key_id == "projects/sec-proj/locations/europe-west1/keyRings/sec/cryptoKeys/ci-attest"
    error_message = "The grant is on the key of the version."
  }
  assert {
    condition     = local.runtime_attestation_env["JOBVM_ATTEST_KEY"] == "projects/sec-proj/locations/europe-west1/keyRings/sec/cryptoKeys/ci-attest/cryptoKeyVersions/3"
    error_message = "The controller signs with the version of the customer."
  }
  assert {
    condition     = !contains(local.apis, "cloudkms.googleapis.com")
    error_message = "A key of the customer: the module does not turn on the API."
  }
}

run "needs_profiles_bucket" {
  command = plan

  variables {
    runtime_attestation  = true
    ebpf_profiles_bucket = false
  }

  expect_failures = [var.runtime_attestation]
}

# Threat model: the legacy upload gives job code create on the whole profiles
# bucket, so Terraform refuses it with the attestation.
run "refuses_legacy_upload" {
  command = plan

  variables {
    runtime_attestation         = true
    ebpf_profiles_legacy_upload = true
  }

  expect_failures = [var.runtime_attestation]
}

run "legacy_upload_without_attestation" {
  command = plan

  variables {
    ebpf_profiles_legacy_upload = true
  }

  assert {
    condition     = length(google_storage_bucket_iam_member.runner_profiles) == 1
    error_message = "Without the attestation, the legacy upload still works."
  }
}

run "bad_key" {
  command = plan

  variables {
    runtime_attestation         = true
    runtime_attestation_kms_key = "projects/p/locations/l/keyRings/r/cryptoKeys/k"
  }

  expect_failures = [var.runtime_attestation_kms_key]
}
