# The texts of the alert policies (alert_texts.tf): each text has the same
# parts, with a link to the admin console when it is on, else a jobvm
# command. An offline plan with mock providers: `tofu test` or
# `terraform test` in terraform/.

mock_provider "google-beta" {}

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      name   = "projects/jobvm-fake-project/serviceAccounts/jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      email  = "jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
      member = "serviceAccount:jobvm-mock@jobvm-fake-project.iam.gserviceaccount.com"
    }
  }
  mock_data "google_project" {
    defaults = {
      number = "123456789012"
    }
  }
}

mock_provider "random" {}
mock_provider "time" {}

mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code = 404
    }
  }
}

mock_provider "http" {
  alias = "published"
  mock_data "http" {
    defaults = {
      status_code = 200
    }
  }
}

variables {
  project_id              = "jobvm-fake-project"
  allowed_owners          = ["octo-org"]
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
  # The options of all alert policies.
  alerts                   = {}
  canary                   = { enabled = true, repo = "octo-org/canary" }
  egress_alert_email       = "ci-security@example.com"
  serverless_runners       = true
  serverless_seal_rotation = true
  serverless_images        = { base = "us-central1-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
}

run "console_off" {
  command = plan

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : length(p) == 1]) && length(local.alert_steps) == 19
    error_message = "the test needs all the alert policies; add a new policy to alert_steps and to this test"
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : length(regexall("^[^\n]+\\n\\n\\*\\*Do jobs stop\\?\\*\\* [^\n]+\\n\\n\\*\\*First:\\*\\* [^\n]+(\\n\\n`[^`\n]+`)?\\n\\n\\*\\*Then:\\*\\* [^\n]+$", p[0].documentation[0].content)) == 1])
    error_message = "each text has the parts: what occurred, Do jobs stop?, First, Then"
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : strcontains(p[0].documentation[0].content, "**First:** run this command:\n\n`jobvm ${local.alert_steps[k].cmd} --project PROJECT`\n") && !strcontains(p[0].documentation[0].content, "/console") && !strcontains(p[0].documentation[0].content, ".run.app")])
    error_message = "with the console off, each text has a jobvm command and no console address"
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : length(p[0].documentation[0].content) <= 4096 && length(base64encode(p[0].documentation[0].content)) <= 5464 && !strcontains(p[0].documentation[0].content, "jobvm-fake-project")])
    error_message = "a text is at most 4,096 bytes (the limit of Cloud Monitoring is 8,192 characters), and it has no project ID"
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : p[0].display_name == "JobVM: ${local.alert_steps[k].title}" && length(p[0].display_name) < 80])
    error_message = "the title of a policy has the install name and what a person sees, and it is below 80 characters"
  }
}

run "console_token" {
  command = plan
  variables {
    enable_console = true
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : contains(["spend_check_errors", "seal_rotation"], k) ? strcontains(p[0].documentation[0].content, "**First:** run this command:\n\n`jobvm ${local.alert_steps[k].cmd} --project PROJECT`\n") && !strcontains(p[0].documentation[0].content, "/console") : strcontains(p[0].documentation[0].content, "**First:** open [${local.alert_steps[k].label}](https://jobvm-controller-123456789012.us-central1.run.app${local.alert_steps[k].path}).")])
    error_message = "with the console on, each text links to its console page; two policies have no page and keep the command"
  }
}

run "console_iap" {
  command = plan
  variables {
    console_iap_members = ["user:ops@example.com"]
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : contains(["spend_check_errors", "seal_rotation"], k) ? strcontains(p[0].documentation[0].content, "**First:** run this command:\n\n`jobvm ${local.alert_steps[k].cmd} --project PROJECT`\n") && !strcontains(p[0].documentation[0].content, "/console") : strcontains(p[0].documentation[0].content, "**First:** open [${local.alert_steps[k].label}](https://jobvm-console-123456789012.us-central1.run.app${local.alert_steps[k].path}).")])
    error_message = "with the console on, each text links to its console page; two policies have no page and keep the command"
  }
}

run "console_token_and_iap" {
  command = plan
  variables {
    enable_console      = true
    console_iap_members = ["user:ops@example.com"]
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : contains(["spend_check_errors", "seal_rotation"], k) ? strcontains(p[0].documentation[0].content, "**First:** run this command:\n\n`jobvm ${local.alert_steps[k].cmd} --project PROJECT`\n") && !strcontains(p[0].documentation[0].content, "/console") : strcontains(p[0].documentation[0].content, "**First:** open [${local.alert_steps[k].label}](https://jobvm-console-123456789012.us-central1.run.app${local.alert_steps[k].path}).")])
    error_message = "with the console on, each text links to its console page; two policies have no page and keep the command"
  }
}

run "name_and_region" {
  command = plan
  variables {
    name              = "ci-a"
    region            = "europe-west4"
    enable_console    = true
    serverless_images = { base = "europe-west4-docker.pkg.dev/jobvm-fake-project/jobvm/cloudrun-base:2.338.2" }
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : contains(["spend_check_errors", "seal_rotation"], k) ? strcontains(p[0].documentation[0].content, "**First:** run this command:\n\n`jobvm ${local.alert_steps[k].cmd} --project PROJECT --region europe-west4 --name ci-a`\n") && !strcontains(p[0].documentation[0].content, "/console") : strcontains(p[0].documentation[0].content, "**First:** open [${local.alert_steps[k].label}](https://ci-a-controller-123456789012.europe-west4.run.app${local.alert_steps[k].path}).")])
    error_message = "with the console on, each text links to its console page; two policies have no page and keep the command"
  }

  assert {
    condition = alltrue([for k, p in {
      no_capacity        = google_monitoring_alert_policy.no_capacity
      launch_errors      = google_monitoring_alert_policy.launch_errors
      no_webhook         = google_monitoring_alert_policy.no_webhook
      queue_start        = google_monitoring_alert_policy.queue_start
      queue_start_burn   = google_monitoring_alert_policy.queue_start_burn
      infra_failures     = google_monitoring_alert_policy.infra_failures
      zombies            = google_monitoring_alert_policy.zombies
      task_delay         = google_monitoring_alert_policy.task_delay
      quota              = google_monitoring_alert_policy.quota
      advice_age         = google_monitoring_alert_policy.advice_age
      image_age          = google_monitoring_alert_policy.image_age
      license            = google_monitoring_alert_policy.license
      license_events     = google_monitoring_alert_policy.license_events
      canary             = google_monitoring_alert_policy.canary
      provisioning       = google_monitoring_alert_policy.provisioning
      github_budget      = google_monitoring_alert_policy.github_budget
      egress_email       = google_monitoring_alert_policy.egress_email
      spend_check_errors = google_monitoring_alert_policy.spend_check_errors
      seal_rotation      = google_monitoring_alert_policy.seal_rotation
    } : p[0].display_name == "JobVM (ci-a): ${local.alert_steps[k].title}" && length(p[0].display_name) < 80])
    error_message = "the title of a policy has the install name and what a person sees, and it is below 80 characters"
  }
}

run "license_warns" {
  command = plan

  assert {
    condition     = strcontains(google_monitoring_alert_policy.license[0].documentation[0].content, "JobVM only gives warnings") && strcontains(google_monitoring_alert_policy.license_events[0].documentation[0].content, "JobVM only gives warnings")
    error_message = "by default the license only gives warnings"
  }
}

run "license_enforced" {
  command = plan
  variables {
    license_enforce = true
  }

  assert {
    condition     = strcontains(google_monitoring_alert_policy.license[0].documentation[0].content, "at most 2 jobs run at the same time") && strcontains(google_monitoring_alert_policy.license_events[0].documentation[0].content, "at most 2 jobs run at the same time")
    error_message = "with license_enforce, the text tells the limit of 2 jobs"
  }
}
