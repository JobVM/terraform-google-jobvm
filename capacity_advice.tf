# Capacity advice (https://jobvm.dev/docs/capacity-advice).
#
# The controller reads the Compute Engine capacity advice for spot VMs in
# the background and uses it to order the zones of a spot option and to
# skip spot options with a low score. An error changes nothing (fail-open).
#
# IAM: the call needs compute.advice.capacity. The narrowest predefined
# role with it is roles/compute.viewer (read only). A custom role would
# need iam.roles.create for the person who applies (not in the documented
# set of https://jobvm.dev/docs/ai/gcp). main.tf grants the role with capacity_advice.

variable "capacity_advice" {
  description = "Poll Compute Engine spot capacity advice each capacity_advice_interval to order zones and skip low-score spot options. Grants roles/compute.viewer to the controller. Fail-open: errors change nothing."
  type        = bool
  default     = true
}

variable "capacity_advice_interval" {
  description = "The refresh interval of the capacity advice cache (a Go duration, 1m or more). Each refresh makes one call for each region and machine type (up to 5 types for each region)."
  type        = string
  default     = "10m"
  validation {
    condition     = can(regex("^([0-9]+h)?([0-9]+m)?([0-9]+s)?$", var.capacity_advice_interval)) && var.capacity_advice_interval != ""
    error_message = "capacity_advice_interval must be a duration such as 10m or 1h."
  }
}

variable "capacity_advice_threshold" {
  description = "The launcher skips a spot option whose capacity advice score is below this value, unless the region then has no option. 0: no skip, only the zone order."
  type        = number
  default     = 0.3
  validation {
    condition     = var.capacity_advice_threshold >= 0 && var.capacity_advice_threshold <= 1
    error_message = "capacity_advice_threshold must be from 0 to 1."
  }
}

# Spot history (https://jobvm.dev/docs/capacity-advice, "Spot preemption history").
#
# Once a day the janitor reads the spot preemption rate (30 days, each
# zone) and the spot list price (1 year, each region) of the machine types
# of the capacity advice: POST .../advice/capacityHistory of the beta API
# (Preview). The events spot.history go to the insights view spot_history
# and to the optimizer rule spot_zone. IAM: compute.advice.capacityHistory,
# also in roles/compute.viewer (main.tf grants it with spot_history).
variable "spot_history" {
  description = "Read Google spot history daily (beta API, Preview) for capacity-advice zones and types: 30-day preemption rate and 1-year price. Writes spot.history events (spot_history view, spot_zone rule). Grants roles/compute.viewer. Errors change nothing."
  type        = bool
  default     = true
}
