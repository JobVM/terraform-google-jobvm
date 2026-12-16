# Worker pools.
#
# A worker pool is a set of hosts that run jobvm-worker. The control plane
# never opens a connection to a worker host: the worker calls the
# controller URL over HTTPS (heartbeat, long-poll, claim, status).
#
# Each pool has a token. Secret Manager holds only the SHA-256 hash of the
# token (the secret token_secret). The controller gets the hash as a file
# (a Cloud Run secret volume with version "latest") and reads it again
# after 30 s. To revoke a token, add a new secret version: a new hash, or
# the text "revoked".
#
# The offers and the heartbeats are in the state store (the artifacts
# bucket, state/workerpools/...), so all controller instances see them.

locals {
  worker_pool_mount = "/run/jobvm/worker-pools"
  worker_pools_env = jsonencode([for p in var.worker_pools : {
    name              = p.name
    order             = p.order
    token_sha256_file = "${local.worker_pool_mount}/${p.name}/token-sha256"
    max_cpu           = p.max_cpu
    max_ram_gb        = p.max_ram_gb
    arch              = p.arch
    images            = p.images
    gpu               = p.gpu
    overflow_after    = p.overflow_after
    labeled_only      = p.labeled_only
    allowed_repos     = p.allowed_repos
    claim_timeout     = p.claim_timeout
    lease             = p.lease
    heartbeat_timeout = p.heartbeat_timeout
  }])
}

# The controller reads the token hash of each pool.
resource "google_secret_manager_secret_iam_member" "controller_worker_pool" {
  for_each  = { for p in var.worker_pools : p.name => p.token_secret }
  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.controller.email}"
}
