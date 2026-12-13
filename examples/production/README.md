# Production example

`main.tf` is the recommended production setup of one JobVM install on
Google Cloud for GitHub Actions. The page
https://jobvm.dev/docs/golden-setup gives the reason and the cost of each
value.

## Use

The CLI writes this file with your project, region and owner:

```sh
jobvm install --production --project PROJECT --owner ORG
jobvm init --production --yes --provider gcp --project PROJECT --owner ORG
```

To use the file without the CLI:

1. Copy `main.tf` into an empty folder.
2. Replace `acme-ci-prod` with your project ID, `us-central1` with your
   region and `acme` with your GitHub organization or user.
3. Set the lines with `# ` in front that apply to you: the state bucket,
   the overflow regions, your images, the service accounts, the vCPU
   cap, the budget stop, the alert e-mail addresses and the license ID.
4. Run `terraform init` and `terraform plan`. Read the plan.
5. Run `terraform apply`.

OpenTofu 1.9 or later works the same: use `tofu` in place of `terraform`.

## What the values do

| Value | Effect |
| --- | --- |
| `egress = "external_ip"` | Each VM gets an external IP and no inbound traffic. No Cloud NAT start delay. |
| `spot_*` | Spot VMs first. A preempted job runs again on on-demand VMs. These are the module defaults. |
| `repo_config_limits` | A repository config cannot ask for more than 32 vCPUs, 128 GB RAM, 300 GB disk or 6 hours. |
| `spend_limit_daily_usd`, `spend_limit_monthly_usd` | The controller refuses new jobs when the estimated spend of the UTC day or month reaches the limit. Running jobs continue. Set your own numbers. |
| `alerts = {}` | All alert policies of the module, with the default thresholds. |
| `billing_export_dataset` | A BigQuery dataset for the Cloud Billing export (the real cost of each job). |
| `vendor_telemetry` | One summary with counts each day. `false` turns it off. |

The values that are not set keep the module defaults. The list of all
variables: https://jobvm.dev/docs/knobs.
