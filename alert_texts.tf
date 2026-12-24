# --- The first step in the text of each alert ---------------------------------
#
# A person reads an alert on a phone. Each alert text has the same parts:
# what occurred, "Do jobs stop?", "First" (one page or one command) and
# "Then". This file makes "First":
#   - console on (console.tf): a link to the page of the admin console that
#     shows the cause. With console_iap_members, the link opens the IAP
#     service, else the controller.
#   - console off, or no page shows the cause (page = ""): a jobvm command.
# A test of the controller checks that each page, check and event exists.
# The command has the placeholder PROJECT: an alert text has no project ID.
# It has its own paragraph with no other text: Google does not list code
# spans in its Markdown subset, so a message can show the backticks.
locals {
  alert_console = local.console_iap ? local.console_url : (var.enable_console ? local.controller_url : "")
  alert_cli     = " --project PROJECT${var.region == "us-central1" ? "" : " --region ${var.region}"}${var.name == "jobvm" ? "" : " --name ${var.name}"}"

  # The effect of a license that is not valid (license_enforce, license.tf).
  alert_license_effect = var.license_enforce ? "Without a valid lease, at most 2 jobs run at the same time, and the other jobs wait." : "Without a valid lease, JobVM only gives warnings (license_enforce = false)."

  # POLICY => the page (path), its name (label), and the command (cmd).
  alert_steps = {
    no_capacity        = { path = "/console/events?event=launch.fail", label = "the failed launches", cmd = "events --since 6h --event launch.fail --list 20" }
    launch_errors      = { path = "/console/events?event=launch.fail", label = "the failed launches", cmd = "events --since 6h --event launch.fail --list 20" }
    no_webhook         = { path = "/console/doctor?check=gcp.webhook-intake#gcp.webhook-intake", label = "the check gcp.webhook-intake", cmd = "doctor --stage deployed --only gcp.webhook-intake" }
    queue_start        = { path = "/console/timeline", label = "the time of each start phase", cmd = "timeline --since 24h" }
    queue_start_burn   = { path = "/console/timeline", label = "the time of each start phase", cmd = "timeline --since 24h" }
    infra_failures     = { path = "/console/events?event=job.failure", label = "the failed jobs", cmd = "events --since 6h --event job.failure --list 20" }
    zombies            = { path = "/console/events?event=vm.deleted", label = "the deleted VMs", cmd = "events --since 6h --event vm.deleted --list 20" }
    task_delay         = { path = "/console/doctor?check=gcp.tasks#gcp.tasks", label = "the check gcp.tasks", cmd = "doctor --stage deployed --only gcp.tasks -v" }
    quota              = { path = "/console/quotas", label = "the quotas", cmd = "quota plan" }
    advice_age         = { path = "/console/capacity", label = "the capacity advice", cmd = "doctor --stage deployed --only gcp.capacity-advice" }
    image_age          = { path = "/console/doctor?check=gcp.images#gcp.images", label = "the check gcp.images", cmd = "doctor --stage deployed --only gcp.images -v" }
    license            = { path = "/console", label = "the overview, line \"License\"", cmd = "license status" }
    license_events     = { path = "/console/events?event=license.state", label = "the license events", cmd = "events --since 2d --event license.state --list 20" }
    canary             = { path = "/console/events?event=canary.run", label = "the canary runs", cmd = "events --since 6h --event canary.run --list 20" }
    provisioning       = { path = "/console/doctor?check=gcp.provisioning#gcp.provisioning", label = "the check gcp.provisioning", cmd = "doctor --stage deployed --only gcp.provisioning" }
    github_budget      = { path = "/console/github", label = "the GitHub rate limits", cmd = "doctor --stage deployed --only gcp.github-budget" }
    egress_email       = { path = "/console/events?event=egress.alert", label = "the egress alerts", cmd = "events --since 6h --event egress.alert --list 20" }
    spend_check_errors = { path = "", label = "", cmd = "spend status" }                               # no page reads the spend ledger
    seal_rotation      = { path = "", label = "", cmd = "doctor --stage deployed --only gcp.secrets" } # the console cannot read the secrets
  }
  alert_first = { for k, s in local.alert_steps : k => (
    local.alert_console != "" && s.path != ""
    ? "**First:** open [${s.label}](${local.alert_console}${s.path})."
    : "**First:** run this command:\n\n`jobvm ${s.cmd}${local.alert_cli}`"
  ) }
}
