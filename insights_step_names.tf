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
  description = "Opt-in: map step IDs to display names from runner diagnostic logs (needs insights). Writes up to 60 names (128 bytes max; customer text kept in this project) on job.timeline. Default false (no log scan). See https://jobvm.dev/docs/events."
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
