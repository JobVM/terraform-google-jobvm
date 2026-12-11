# --- Agent delivery -------------------------------------------------------------
#
# The controller puts the Linux agent (startup.sh) into the instance
# metadata of each runner VM. GCE refuses a metadata value of more than
# 256 KiB, and the agent is near that limit. With "gzip" (the default),
# the key startup-script has a small loader, and the key jobvm-agent-gz
# has the agent as base64 of gzip. The loader checks the SHA-256 of the
# agent and then runs it. With "direct", startup-script has the agent, as
# before the loader. The controller uses gzip when the agent is too large
# for the direct mode.

variable "agent_delivery" {
  description = "How the controller puts the Linux agent (startup.sh) into the VM metadata: \"gzip\" (the default: a small loader in startup-script, and the agent as base64 of gzip in the key jobvm-agent-gz; the loader checks the SHA-256 and runs the agent) or \"direct\" (the agent in startup-script, as before the loader). GCE refuses a metadata value of more than 256 KiB. When the agent is larger than that limit, the controller uses gzip also for \"direct\"."
  type        = string
  default     = "gzip"
  validation {
    condition     = contains(["gzip", "direct"], var.agent_delivery)
    error_message = "agent_delivery must be gzip or direct."
  }
}

locals {
  # The controller env of this part (vendor_telemetry.tf).
  agent_delivery_env = { JOBVM_AGENT_DELIVERY = var.agent_delivery }
}
