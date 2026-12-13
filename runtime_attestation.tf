# --- Runtime attestation of each job (opt-in) --------------------------------
#
# See https://jobvm.dev/docs/ebpf. At the job end, the controller
# reads the per-job files of the VM from the profiles bucket (the exec
# trace, the flow file, the inventory, the report and the subjects of the
# job), builds an in-toto runtime-trace statement with their digests, and
# signs it with a Cloud KMS key that only the controller service account
# can use. The VM never sees the key. The envelope goes to attestations/ of
# the profiles bucket, where the VMs have no access.
#
# The key: by default, Terraform makes a key ring and an EC P-256 signing
# key (software protection) in the region. runtime_attestation_kms_key
# names a key version of your own instead; Terraform then only grants the
# sign role on it to the controller service account.
#
# A key ring cannot be deleted in Google Cloud. terraform destroy removes
# the key versions after the scheduled destroy time (30 days by default);
# the key ring stays. Keep a copy of the public key: it still checks the
# old attestations.

variable "runtime_attestation" {
  description = "Opt-in. Sign a runtime attestation of each job with the eBPF plugin: an in-toto runtime-trace statement with the digests of the exec trace, the flow file and the inventory, and the network destinations, signed by the controller with a Cloud KMS key (https://jobvm.dev/docs/ebpf). The VMs and the job code have no access to the key. Needs ebpf_profiles_bucket. Not tested on Google Cloud yet. false (default): no key, no attestation."
  type        = bool
  default     = false
  validation {
    condition     = !var.runtime_attestation || var.ebpf_profiles_bucket
    error_message = "runtime_attestation needs ebpf_profiles_bucket = true: the statement uses the per-job files of the profiles bucket."
  }
  validation {
    # Threat model: the legacy upload gives job code
    # create on the whole profiles bucket. A job can then create the
    # attestation object of another job, or files in the folder of
    # another VM, and the controller signs false content.
    condition     = !var.runtime_attestation || !var.ebpf_profiles_legacy_upload
    error_message = "runtime_attestation and ebpf_profiles_legacy_upload cannot both be true: with the legacy upload, job code can create the files and the attestation of another job. Rebuild the images with a new JobVM image build and set ebpf_profiles_legacy_upload = false."
  }
}

variable "runtime_attestation_kms_key" {
  description = "With runtime_attestation: a Cloud KMS key version of your own that signs the attestations, projects/P/locations/L/keyRings/R/cryptoKeys/K/cryptoKeyVersions/N. The algorithm must be EC_SIGN_P256_SHA256 or RSA_SIGN_PKCS1_2048/3072/4096_SHA256. Terraform grants roles/cloudkms.signerVerifier on the key to the controller service account. Null (default): Terraform makes the key ring <name>-attest-<hex> and the key runtime-attestation in region."
  type        = string
  default     = null
  validation {
    condition     = var.runtime_attestation_kms_key == null || can(regex("^projects/[^/]+/locations/[^/]+/keyRings/[^/]+/cryptoKeys/[^/]+/cryptoKeyVersions/[0-9]+$", var.runtime_attestation_kms_key))
    error_message = "runtime_attestation_kms_key must be a key version: projects/P/locations/L/keyRings/R/cryptoKeys/K/cryptoKeyVersions/N."
  }
}

variable "runtime_attestation_days" {
  description = "With runtime_attestation: the days that the profiles bucket keeps an attestation (attestations/). The per-job files keep ebpf_profiles_days."
  type        = number
  default     = 400
  validation {
    condition     = var.runtime_attestation_days >= 1 && var.runtime_attestation_days <= 3650 && floor(var.runtime_attestation_days) == var.runtime_attestation_days
    error_message = "runtime_attestation_days must be a whole number from 1 to 3650."
  }
}

locals {
  attest_on       = var.runtime_attestation && local.ebpf_profiles_on
  attest_make_key = local.attest_on && var.runtime_attestation_kms_key == null
  # The key version that signs, and its key (for the IAM grant).
  attest_key_version = !local.attest_on ? "" : (
    local.attest_make_key ? "${google_kms_crypto_key.attest[0].id}/cryptoKeyVersions/1" : var.runtime_attestation_kms_key
  )
  attest_crypto_key = local.attest_key_version == "" ? "" : regex("^(.*)/cryptoKeyVersions/[0-9]+$", local.attest_key_version)[0]
  # The per-job files that the attestation statement of a job reads.
  attest_files = ["exec.jsonl.gz", "net.jsonl.gz", "inventory.json.gz", "subjects.txt"]
  # The controller env of this part (vendor_telemetry.tf).
  runtime_attestation_env = local.attest_on ? {
    JOBVM_ATTEST     = "true"
    JOBVM_ATTEST_KEY = local.attest_key_version
  } : {}
}

resource "google_kms_key_ring" "attest" {
  count      = local.attest_make_key ? 1 : 0
  project    = var.project_id
  name       = "${var.name}-attest-${random_id.bucket.hex}"
  location   = var.region
  depends_on = [google_project_service.apis]
}

resource "google_kms_crypto_key" "attest" {
  count    = local.attest_make_key ? 1 : 0
  name     = "runtime-attestation"
  key_ring = google_kms_key_ring.attest[0].id
  purpose  = "ASYMMETRIC_SIGN"
  version_template {
    algorithm        = "EC_SIGN_P256_SHA256"
    protection_level = "SOFTWARE"
  }
  labels = { jobvm-install = lower(var.name) }
}

# Only the controller signs. The runner service account and the
# repository service accounts get no role on the key.
resource "google_kms_crypto_key_iam_member" "controller_attest" {
  count         = local.attest_on ? 1 : 0
  crypto_key_id = local.attest_crypto_key
  role          = "roles/cloudkms.signerVerifier"
  member        = "serviceAccount:${google_service_account.controller.email}"
}

# The controller creates the envelopes under attestations/ (create only:
# no overwrite, no delete). The VMs have no role there: their upload
# policy covers only jobs/DATE/VM/.
resource "google_storage_bucket_iam_member" "controller_attest_create" {
  count  = local.attest_on ? 1 : 0
  bucket = google_storage_bucket.profiles[0].name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title       = "jobvm-attestations"
    description = "Only the runtime attestations attestations/."
    expression  = "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.profiles[0].name}/objects/attestations/\")"
  }
}

output "runtime_attestation_key" {
  description = "The Cloud KMS key version that signs the runtime attestations (runtime_attestation); null when off. Get the public key: gcloud kms keys versions get-public-key N --key K --keyring R --location L --project P --output-file attest.pub."
  value       = local.attest_on ? local.attest_key_version : null
}
