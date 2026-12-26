# --- Step ID to step name map from the runner worker log (opt-in) -----------
#
# When enabled with insights, the controller sets JOBVM_INSIGHTS_STEP_NAMES
# and passes VM metadata jobvm-step-names=true to Linux runner VMs. After the
# runner exits, the agent reads the runner worker diagnostic logs once (no
# background watcher) and writes the guest attribute jobvm/stepnames (at most
# 60 steps, 8 KiB). The controller validates it and adds details.step_name_list
# and details.health.steps[].name on job.timeline so the step_facts view maps
# IDs such as __run_2 directly to step names without relying only on position.

variable "insights_step_names" {
  description = "Opt-in: show the display names of the job steps in the events, not only the GitHub step IDs (such as __run_2). Needs insights = true. Tells Linux runner VMs to read the runner worker diagnostic logs once after the runner exits and map the step IDs to the names (https://jobvm.dev/docs/events). The controller writes details.step_name_list and details.health.steps[].name on job.timeline (at most 60 steps, names cut to 128 bytes). Unnamed run steps use their first line, as GitHub names them. Step names are customer text and stay in this project. false (default): off, with no extra env variable, VM metadata, or log scan on the VM."
  type        = bool
  default     = false
}

locals {
  insights_step_names_on = var.insights_step_names && var.insights
  # The controller env of this part (vendor_telemetry.tf).
  insights_step_names_env = local.insights_step_names_on ? {
    JOBVM_INSIGHTS_STEP_NAMES = "true"
  } : {}
}

check "insights_step_names_needs" {
  assert {
    condition     = !var.insights_step_names || var.insights
    error_message = "insights_step_names needs insights = true; step name collection stays off."
  }
}
