# The recommended production setup of one JobVM install on Google Cloud
# for GitHub Actions. https://jobvm.dev/docs/golden-setup gives the reason
# and the cost of each value.
#
# jobvm init --production and jobvm install --production write this file
# with your project, region and owner. To use the file without the CLI,
# replace the example values acme-ci-prod, us-central1 and acme, set the
# module source to a release tag (see README.md), and set max_vms (the
# CLI writes max_vms = 10; the module default is no cap).
#
# A line with "# " in front needs a value that only you know. Remove the
# "# " and set the value. Then run terraform plan, read the plan, and run
# terraform apply (or tofu, OpenTofu 1.9 or later).

terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 7.0, < 8.0"
    }
  }

  # Keep the state in a GCS bucket. The state holds secrets: give only the
  # operators of the install access to the bucket.
  # backend "gcs" {
  #   bucket = "acme-tfstate"
  #   prefix = "jobvm/acme-ci-prod/jobvm"
  # }
}

provider "google" {
  project = "acme-ci-prod"
  region  = "us-central1"
}

module "jobvm" {
  # The module of one release tag (git::https://...?ref=vX.Y.Z).
  source = "git::https://github.com/jobvm/terraform-google-jobvm.git?ref=v1.3.0"

  project_id     = "acme-ci-prod"
  region         = "us-central1"
  allowed_owners = ["acme"]

  # --- Production settings (https://jobvm.dev/docs/golden-setup) ---

  # Egress: an external IP on each VM and no inbound traffic. No fixed cost, no start delay.
  egress = "external_ip"

  # Spot first. A preempted job runs again on on-demand VMs (the module defaults).
  spot_strategy     = "spot-first"
  spot_retry        = "on_demand"
  spot_max_attempts = 3

  # Overflow regions on the same continent as region, for jobs without quota or capacity.
  # overflow_regions = ["us-east1"]

  # The limits of a repository config (.github/jobvm.yml). They fit a new project.
  repo_config_limits = {
    max_cpu     = 32
    max_ram_gb  = 128
    max_disk_gb = 300
    max_hours   = 6
  }

  # The image alias full: the public JobVM full image (the software of the GitHub ubuntu-24.04 runner).
  # images = {
  #   full = {
  #     x64   = "projects/jobvm-public/global/images/family/jobvm-runner-ubuntu-2404-full"
  #     arm64 = "projects/jobvm-public/global/images/family/jobvm-runner-ubuntu-2404-full-arm64"
  #   }
  # }

  # Only for images that you build in this project. Not set: the public JobVM images of the release.
  # image_x64   = "projects/acme-ci-prod/global/images/family/jobvm-runner-ubuntu-2404"
  # image_arm64 = "projects/acme-ci-prod/global/images/family/jobvm-runner-ubuntu-2404-arm64"

  # Cloud access: a service account that you create, for each owner/* key (organization runners).
  # repo_service_accounts = {
  #   "acme/*" = "ci-acme@acme-ci-prod.iam.gserviceaccount.com"
  # }

  # Spend limits in USD (estimate): about 2 times a normal day and 1.2 times a normal month.
  spend_limit_daily_usd   = 150
  spend_limit_monthly_usd = 3000

  # The most vCPUs of all runner VMs at the same time. Keep it under the CPU quota of the region.
  # max_vcpus = 512

  # Not a part of this setup: the budget stop on the real cost. It needs roles/billing.costsManager.
  # budget_amount          = 3500
  # budget_billing_account = "000000-000000-000000"
  # budget_stop_percent    = 100

  # All alert policies with their default thresholds.
  alerts = {}

  # The e-mail addresses that get the alerts.
  # alert_emails = ["ci-oncall@acme.example"]

  # Canary jobs: a tiny job each 15 minutes on a repository with the canary workflow file.
  # canary = {
  #   enabled = true
  #   repo    = "acme/jobvm-canary"
  # }

  # A BigQuery dataset for the Cloud Billing export. Turn on the export in the billing account.
  billing_export_dataset = "jobvm_billing"

  # Your JobVM license ID, when you have one (no license is needed until
  # 2027-02-12). Keep it secret, as a token.
  # license_id = ""

  # Vendor telemetry: one summary with counts and start times (no names) each day
  # to license.jobvm.dev. false: none.
  vendor_telemetry = true

  # --- End of the production settings ---
}

output "webhook_url" {
  value = module.jobvm.webhook_url
}

output "webhook_secret_id" {
  value = module.jobvm.webhook_secret_id
}

output "artifacts_bucket" {
  value = module.jobvm.artifacts_bucket
}

output "runner_service_account" {
  value = module.jobvm.runner_service_account
}

output "console_url" {
  value = module.jobvm.console_url
}

output "egress_ips" {
  value = module.jobvm.egress_ips
}

output "proxy_url" {
  value = module.jobvm.proxy_url
}

output "docker_layer_cache_repo" {
  value = module.jobvm.docker_layer_cache_repo
}

# Open this page once to create the GitHub App. It holds the setup token:
# do not paste it into chat or tickets.
output "setup_url" {
  value     = module.jobvm.setup_url
  sensitive = true
}
