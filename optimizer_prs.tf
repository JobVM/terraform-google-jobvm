# --- Draft pull requests of the optimizer (opt-in) ----------------------------
#
# Off by default. See https://jobvm.dev/docs/optimize ("Draft pull requests").
# With optimizer_pull_requests = true (and enable_console = true), an operator
# can open a draft pull request from the console, the REST API or the CLI.
# The MCP tool API never exposes this action. Every pull request stays a draft
# on branch jobvm-optimizer/<finding-id>; JobVM never merges pull requests.
#
# Permissions: the GitHub App or token of the install needs "Contents: write"
# and "Pull requests: write" on the target repository.

variable "optimizer_pull_requests" {
  description = "Opt-in: let operators open draft PRs from optimizer findings via console/API/CLI (needs enable_console, Contents: write, Pull requests: write). MCP never opens PRs; JobVM never merges. Default false (no GitHub writes). https://jobvm.dev/docs/optimize."
  type        = bool
  default     = false
}

locals {
  optimizer_prs_on = var.optimizer_pull_requests && var.enable_console
  # The controller env of this part (vendor_telemetry.tf).
  optimizer_prs_env = {
    JOBVM_OPTIMIZER_PULL_REQUESTS = tostring(local.optimizer_prs_on)
  }
}
