# JobVM Terraform module for Google Cloud

This module installs JobVM in one Google Cloud project. JobVM runs each
GitHub Actions job on a new VM in your project and deletes the VM after
the job.

## Use

The `jobvm init` command writes a root module that uses this module. Get
`jobvm` from https://github.com/jobvm/cli. You can also write the root
module yourself:

```hcl
module "jobvm" {
  source = "git::https://github.com/jobvm/terraform-google-jobvm.git?ref=vX.Y.Z"

  project_id = "PROJECT"
  # project_id is the only required variable. The other variables are
  # in the *.tf files of the module.
}
```

The list of all variables, with their defaults:
https://jobvm.dev/docs/knobs.

Replace `vX.Y.Z` with a release tag. Each release tag has a module of the
same JobVM version.

For production, start from `examples/production/main.tf`: the
recommended settings, each with a one-line comment
(`jobvm init --production` writes it for your project).

## Requirements

- Terraform 1.9 or later, or OpenTofu 1.9 or later.
- The providers in `main.tf`.

## Contents

| Folder | Contents |
| --- | --- |
| `.` | the root module |
| `modules/egress-proxy` | the managed egress proxy pair |
| `modules/self-nat` | the self-managed NAT VMs (`egress = "self_nat"`) |
| `examples/` | examples |
| `tests/` | offline tests with mock providers (`tofu test` or `terraform test`) |
| `dashboards/`, `insights/` | the Cloud Monitoring dashboards and the BigQuery views of the module |
