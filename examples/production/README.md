# Production example

`main.tf` is the recommended production setup of one JobVM install on
Google Cloud for GitHub Actions. The page
https://jobvm.dev/docs/golden-setup gives the reason and the cost of each
value.

## Use

The CLI writes this file with your project, region and owner. Use one
of these commands. The first also runs the install:

```sh
jobvm install --production --project PROJECT --region us-central1 \
  --owner ORG --state-bucket BUCKET
```

```sh
jobvm init --production --yes --provider gcp --project PROJECT \
  --region us-central1 --owner ORG --state-bucket BUCKET \
  --create-state-bucket
```

The CLI also writes `max_vms = 10` (the fleet cap). Without the CLI,
the module default is no cap.

To use the file without the CLI:

1. Copy `main.tf` of a module release into an empty folder. In a
   release, the module `source` is
   `git::https://github.com/jobvm/terraform-google-jobvm.git?ref=vVERSION`.
   In the source repository, it is `../..`: change it to the release
   source.
2. Replace `acme-ci-prod` with your project ID, `us-central1` with your
   region and `acme` with your GitHub organization or user.
3. Set the spend limits (`spend_limit_daily_usd = 150`,
   `spend_limit_monthly_usd = 3000`) to your own numbers. These lines
   are on. A busy team can reach 150 USD in one day, and then the
   controller refuses new jobs.
4. Set the lines with `# ` in front that apply to you: the state bucket,
   the overflow regions, the full image, your own images, the service
   accounts, the vCPU cap, the alert e-mail addresses, the canary
   repository and the license ID. Keep the `# ` in front of the
   `budget_*` lines: this setup does not use the budget stop.
   Set `alert_emails` (or `alert_slack`): without a channel, the alert
   policies send no notification. They show only in Cloud Monitoring.
5. Run `terraform init` and `terraform plan`. Read the plan.
6. Run `terraform apply`.

OpenTofu 1.9 or later works the same: use `tofu` in place of `terraform`.

## What the values do

| Value | Effect |
| --- | --- |
| `egress = "external_ip"` | Each VM gets an external IP and no inbound traffic. This mode has no fixed cost and no start delay. |
| `spot_*` | Spot VMs first. A preempted job runs again on on-demand VMs. These are the module defaults. |
| `images` (`# `) | The public JobVM full image as `image=full`. Without `image_x64` and `image_arm64`, jobs use the public JobVM lite images of the release. |
| `repo_config_limits` | A repository config cannot ask for more than 32 vCPUs, 128 GB RAM, 300 GB disk or 6 hours. |
| `spend_limit_daily_usd`, `spend_limit_monthly_usd` | The controller refuses new jobs when the estimated spend of the UTC day or month reaches the limit. Running jobs continue. Set your own numbers. |
| `alerts = {}` | All alert policies of the module, with the default thresholds. |
| `canary` (`# `) | A tiny job each 15 minutes. It finds a broken start path before your users do. |
| `billing_export_dataset` | A BigQuery dataset for the Cloud Billing export (the real cost of each job). |
| `vendor_telemetry` | One summary with counts and start times (no names) each day. `false` turns it off. |

The values that are not set keep the module defaults. The list of all
variables: https://jobvm.dev/docs/knobs.
