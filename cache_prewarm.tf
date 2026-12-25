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
  description = "Opt-in: turn on cache pre-warm on a push to the default branch. A repository configures prewarm.workflow and prewarm.paths in .github/jobvm.yml on its default branch. When a push to the default branch changes a matching lock file (or GitHub cuts the file list), the controller sends workflow_dispatch for that workflow on the default branch. At most one pre-warm runs at a time per repository (new pushes coalesce into one run), and at most 6 dispatches per repository per hour. The primary GitHub App needs the push webhook event, Contents: read and Actions: write. false (default): push webhooks start no pre-warm workflow (https://jobvm.dev/docs/cache, \"Cache pre-warm\")."
  type        = bool
  default     = false
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  cache_prewarm_env = { JOBVM_CACHE_PREWARM = tostring(var.cache_prewarm) }
}
