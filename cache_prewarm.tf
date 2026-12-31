# --- Cache pre-warm on a default branch push (opt-in) ------------------------
#
# When a push to the default branch changes a lock file, pull request jobs
# miss the new cache key until the default branch CI job finishes and saves
# it. With cache_prewarm = true, a repository can name a short setup and
# install workflow and its lock file paths under prewarm in
# .github/jobvm.yml. On a matching push to the default branch, the
# controller sends workflow_dispatch for that workflow on the default
# branch, with at most one run in flight per repository (coalesced) and at
# most six dispatches per repository per hour by default.
#
# The primary GitHub App must subscribe to the push event and have
# Contents: read and Actions: write (https://jobvm.dev/docs/cache,
# "Cache pre-warm").

variable "cache_prewarm" {
  description = "Opt-in: dispatch prewarm.workflow (.github/jobvm.yml) on default-branch pushes matching prewarm.paths (or truncated lists). Max 1 active run (coalesced) and 6/repo/hour. App needs push event, Contents: read, Actions: write. Default false. https://jobvm.dev/docs/cache."
  type        = bool
  default     = false
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  cache_prewarm_env = { JOBVM_CACHE_PREWARM = tostring(var.cache_prewarm) }
}
