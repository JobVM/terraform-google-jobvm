# --- Actions of the console (opt-in) -----------------------------------------
#
# Off by default. See https://jobvm.dev/docs/runner-lifecycle ("Operator
# modes"). With console_actions = true, a person with a console session can
# pause, drain and resume the install, and re-run the failed jobs of a run.
# Off, the console shows the commands of the jobvm CLI and of the GitHub CLI.
#
# Permissions: no new one. The controller writes the state bucket already, and
# the GitHub App has "Actions: write" for the re-run after a spot preemption.

variable "console_actions" {
  description = "Opt-in: a person with a session of the admin console (or with the console token) can pause, drain and resume this install and re-run failed GitHub jobs. The page Audit shows each action. With the console token or a passkey, no name is known; with console_iap_members, the e-mail address is (https://jobvm.dev/docs/runner-lifecycle). Needs enable_console or console_iap_members. false (default): the console shows the command of the CLI."
  type        = bool
  default     = false
}

locals {
  # The controller env of this part (vendor_telemetry.tf). No entry when it is
  # off, so an install without the setting has no change.
  console_actions_env = var.console_actions && local.console_on ? { JOBVM_CONSOLE_ACTIONS = "true" } : {}
}
