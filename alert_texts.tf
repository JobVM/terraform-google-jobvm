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

  # POLICY => what a person sees (title), the page (path), its name (label), and the command (cmd).
  alert_steps = {
    no_capacity        = { title = "a job waits: no free machine in Google Cloud", path = "/console/events?event=launch.fail", label = "the failed VM starts", cmd = "events --since 6h --event launch.fail --list 20" }
    launch_errors      = { title = "VM starts fail", path = "/console/events?event=launch.fail", label = "the failed VM starts", cmd = "events --since 6h --event launch.fail --list 20" }
    no_webhook         = { title = "GitHub sends no jobs", path = "/console/doctor?check=gcp.webhook-intake#gcp.webhook-intake", label = "the check gcp.webhook-intake", cmd = "doctor --stage deployed --only gcp.webhook-intake" }
    queue_start        = { title = "jobs start slowly", path = "/console/timeline", label = "the time of each start phase", cmd = "timeline --since 24h" }
    queue_start_burn   = { title = "many jobs start slowly this month", path = "/console/timeline", label = "the time of each start phase", cmd = "timeline --since 24h" }
    infra_failures     = { title = "jobs fail because of the infrastructure", path = "/console/jobs?cause=infrastructure&view=failed", label = "the jobs that failed because of the infrastructure", cmd = "events --since 6h --event job.failure --list 20" }
    zombies            = { title = "VMs run without a job", path = "/console/events?event=vm.deleted", label = "the deleted VMs", cmd = "events --since 6h --event vm.deleted --list 20" }
    task_delay         = { title = "job starts are delayed", path = "/console/doctor?check=gcp.tasks#gcp.tasks", label = "the check gcp.tasks", cmd = "doctor --stage deployed --only gcp.tasks -v" }
    quota              = { title = "a Google Cloud quota is almost full", path = "/console/quotas", label = "the quotas", cmd = "quota plan" }
    advice_age         = { title = "the zone advice is old", path = "/console/capacity", label = "the capacity advice", cmd = "doctor --stage deployed --only gcp.capacity-advice" }
    image_age          = { title = "the runner image is old", path = "/console/doctor?check=gcp.images#gcp.images", label = "the check gcp.images", cmd = "doctor --stage deployed --only gcp.images -v" }
    license            = { title = "the license is not valid", path = "/console/install", label = "the page Version and license", cmd = "license status" }
    license_events     = { title = "the license has a problem", path = "/console/events?event=license.state", label = "the license events", cmd = "events --since 2d --event license.state --list 20" }
    canary             = { title = "the canary job fails or starts slowly", path = "/console/events?event=canary.run", label = "the canary runs", cmd = "events --since 6h --event canary.run --list 20" }
    provisioning       = { title = "new jobs may not start", path = "/console/doctor?check=gcp.provisioning#gcp.provisioning", label = "the check gcp.provisioning", cmd = "doctor --stage deployed --only gcp.provisioning" }
    github_budget      = { title = "the GitHub API limit is almost used", path = "/console/github", label = "the GitHub rate limits", cmd = "doctor --stage deployed --only gcp.github-budget" }
    egress_email       = { title = "a job used a new network domain", path = "/console/events?event=egress.alert", label = "the egress alerts", cmd = "events --since 6h --event egress.alert --list 20" }
    spend_check_errors = { title = "the spend limits were not checked", path = "", label = "", cmd = "spend status" }                                            # no page reads the spend ledger
    seal_rotation      = { title = "a key of the serverless runners is not renewed", path = "", label = "", cmd = "doctor --stage deployed --only gcp.secrets" } # the console cannot read the secrets
  }
  # The title of a policy: what the person sees, and the name of an install
  # that is not "jobvm". The console page Alerts has the same titles.
  alert_titles = { for k, s in local.alert_steps : k => "${local.dashboard_prefix}${s.title}" }
  alert_first = { for k, s in local.alert_steps : k => (
    local.alert_console != "" && s.path != ""
    ? "**First:** open [${s.label}](${local.alert_console}${s.path})."
    : "**First:** run this command:\n\n`jobvm ${s.cmd}${local.alert_cli}`"
  ) }
}
