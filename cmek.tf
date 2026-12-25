# --- Customer-managed encryption key (CMEK) ----------------------------------
# With kms_key, these resources use the Cloud KMS key instead of the
# Google default encryption:
#   - the boot disks of the runner VMs (the instance templates and the
#     controller, JOBVM_KMS_KEY),
#   - the sticky disks, the sticky images and their warm-up disks (the
#     controller),
#   - the boot disks of the gateway VMs (egress = managed_proxy, self_nat),
#   - the cache bucket and the artifacts bucket (the controller state):
#     the default key of the bucket,
#   - the Artifact Registry repositories (Docker layer cache, registry
#     mirrors).
# Not covered: Cloud Run, Cloud Tasks, Secret Manager, Cloud Logging and
# BigQuery keep the Google default encryption. The database of the console
# cannot use the key, so JobVM does not make it with kms_key
# (console_database.tf).
#
# The module grants roles/cloudkms.cryptoKeyEncrypterDecrypter on the key
# to the Compute Engine, Cloud Storage and Artifact Registry service
# agents of the project (kms_key_iam = true). Measured boot cost of a
# CMEK boot disk: none (a test of the boot time with and without the key).

variable "kms_key" {
  description = "Cloud KMS key for the VM boot disks, the sticky disks and images, the cache and artifacts buckets and the Artifact Registry repositories: projects/P/locations/REGION/keyRings/R/cryptoKeys/K. The key must be in region. Null: the Google default encryption. Changing it replaces the Artifact Registry repositories (their data is lost)."
  type        = string
  default     = null
  validation {
    condition     = var.kms_key == null || can(regex("^projects/[^/]+/locations/[^/]+/keyRings/[^/]+/cryptoKeys/[^/]+$", var.kms_key))
    error_message = "kms_key must be projects/P/locations/L/keyRings/R/cryptoKeys/K (not a key version)."
  }
  validation {
    condition     = var.kms_key == null || try(split("/", var.kms_key)[3] == var.region, false)
    error_message = "kms_key must be in the location of region: Cloud Storage and Artifact Registry need a key in the same region."
  }
  validation {
    condition     = var.kms_key == null || length(var.overflow_regions) == 0
    error_message = "kms_key does not work with overflow_regions yet: a VM in another region needs a key in that region."
  }
}

variable "kms_key_iam" {
  description = "With kms_key: grant roles/cloudkms.cryptoKeyEncrypterDecrypter on the key to the Compute Engine, Cloud Storage and Artifact Registry service agents of the project. Set false when a key admin grants these roles to these service agents; the Terraform account then needs no rights on the key."
  type        = bool
  default     = true
}

locals {
  kms_key = var.kms_key == null ? "" : var.kms_key
  # The service agents that use the key.
  kms_agents = local.kms_key == "" ? {} : merge(
    {
      compute = "serviceAccount:service-${data.google_project.this.number}@compute-system.iam.gserviceaccount.com"
      storage = "serviceAccount:${data.google_storage_project_service_account.this[0].email_address}"
    },
    var.docker_layer_cache || length(local.registry_mirrors) > 0 || var.controller_image_proxy ? {
      artifactregistry = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-artifactregistry.iam.gserviceaccount.com"
    } : {},
  )
}

# The Cloud Storage service agent. The data source also creates it.
data "google_storage_project_service_account" "this" {
  count   = local.kms_key != "" ? 1 : 0
  project = var.project_id
}

resource "google_kms_crypto_key_iam_member" "agents" {
  for_each      = var.kms_key_iam ? local.kms_agents : {}
  crypto_key_id = local.kms_key
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = each.value
}
