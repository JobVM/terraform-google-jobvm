variable "project_id" {
  description = "The GCP project that runs the controller and the runner VMs."
  type        = string
}

variable "region" {
  description = "The region for Cloud Run, Cloud Tasks, the subnet and the runner VMs."
  type        = string
  default     = "us-central1"
}

variable "zones" {
  description = "Zones for runner VMs, in the order to try. Empty means a, b, c and f of the region."
  type        = list(string)
  default     = []
}

variable "name" {
  description = "A prefix for all resources and the install ID. A lower case letter first, then lower case letters, digits and -. At most 19 characters (the service account ID <name>-controller), and at most 45 characters together with project_id (the bucket <name>-artifacts-<project_id>-<6 hex>)."
  type        = string
  default     = "jobvm"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,18}$", var.name))
    error_message = "name must start with a lower case letter and have only lower case letters, digits and -, 19 characters or fewer: the service account ID <name>-controller has 30 characters at most."
  }
}

variable "controller_image" {
  description = "The container image of the JobVM controller. Empty: the public JobVM image of the module release, ghcr.io/jobvm/controller@DIGEST (release.tf, controller_image_digest). A jobvm_version of dev needs a value. Use a digest (IMAGE@sha256:...) or a fixed tag."
  type        = string
  default     = ""
  validation {
    condition     = var.controller_image != "" || var.jobvm_version != "dev"
    error_message = "jobvm_version is dev: no public controller image has this version. Set controller_image."
  }
}

variable "jobvm_version" {
  description = "The JobVM release version of this install: the controller image, the cache bundle and the collector bundle must have this version (https://jobvm.dev/docs/upgrade). The default is the version of this module."
  type        = string
  default     = "1.4.2"
  validation {
    condition     = can(regex("^([0-9]+[.][0-9]+[.][0-9]+(-[0-9A-Za-z.-]+)?|dev)$", var.jobvm_version))
    error_message = "jobvm_version must be MAJOR.MINOR.PATCH (for example 0.1.0) or dev."
  }
}

variable "github_auth" {
  description = "Existing GitHub credentials. Leave null to create a GitHub App with the setup page (the setup_url output). Or give app_id and a secret with the App private key, or only a secret with a personal token (development only)."
  type = object({
    app_id = optional(string, "")
    # The Secret Manager secret ID that holds the App private key (PEM) or the token.
    # This module does not create the secret value; add a version yourself.
    secret_id = string
  })
  default = null
}

variable "setup_page" {
  description = "GitHub App setup page (setup_url output). auto: on until the first App exists. on: stays on to add Apps. off: always off. Token expires after 24 h; rotate with terraform apply -replace='module.jobvm.random_password.setup_token[0]'. See https://jobvm.dev/docs/github-apps."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "on", "off"], var.setup_page)
    error_message = "setup_page must be \"auto\", \"on\" or \"off\"."
  }
}

variable "runner_scope" {
  description = "auto: organization runners for an organization, repository runners for a personal account. repo or org: that kind for each owner. The App permissions follow it (https://jobvm.dev/docs/github-apps, \"App permissions\")."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "repo", "org"], var.runner_scope)
    error_message = "runner_scope must be \"auto\", \"repo\" or \"org\"."
  }
}

variable "runner_group_id" {
  description = "The runner group for organization runners. 1 is the Default group."
  type        = number
  default     = 1
  validation {
    condition     = var.runner_group_id >= 1 && floor(var.runner_group_id) == var.runner_group_id
    error_message = "runner_group_id must be a whole number, 1 or more."
  }
}

variable "env" {
  description = "The environment name of this install. A job with the label part env=NAME goes only to the install with that env. Empty means the default env."
  type        = string
  default     = ""
}

variable "allowed_owners" {
  description = "GitHub owners (organizations or users) that may use the runners. Empty means all."
  type        = list(string)
  default     = []
}

variable "allowed_public_repos" {
  description = "Public repositories (\"owner/name\") that may use the runners. Empty means none. Fork pull requests stay refused (see fork_prs)."
  type        = list(string)
  default     = []
}

variable "fork_prs" {
  description = "Opt-in: run fork pull_request jobs in fork_prs_repos (strict isolation for all repo jobs, spot only, limits, forced egress allowlist, no cache write, secrets or warm pool). pull_request_target stays refused. Needs allowed_public_repos, cache_keyless. Read https://jobvm.dev/docs/security."
  type        = bool
  default     = false
  validation {
    condition     = !var.fork_prs || length(var.fork_prs_repos) > 0
    error_message = "fork_prs = true needs fork_prs_repos: the public repositories (\"owner/name\") that accept fork pull requests, or [\"*\"] for each entry of allowed_public_repos."
  }
  validation {
    condition     = !var.fork_prs || contains(var.fork_prs_repos, "*") || alltrue([for r in var.fork_prs_repos : contains([for a in var.allowed_public_repos : lower(a)], lower(r))])
    error_message = "With fork_prs = true, each fork_prs_repos entry must also be in allowed_public_repos."
  }
  validation {
    condition     = !var.fork_prs || var.cache_keyless
    error_message = "fork_prs = true needs cache_keyless = true: with the old direct cache mode, a fork job could write the cache bucket."
  }
}

variable "fork_prs_repos" {
  description = "With fork_prs: the public repositories (\"owner/name\") that accept fork pull requests. [\"*\"] means each entry of allowed_public_repos. Each entry must also be in allowed_public_repos."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for r in var.fork_prs_repos : r == "*" || can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", r))])
    error_message = "Each fork_prs_repos entry must be \"owner/name\" or \"*\"."
  }
}

variable "fork_max_vcpus" {
  description = "With fork_prs: the largest machine of a fork job, in vCPUs. A label for a larger machine gets this size."
  type        = number
  default     = 4
  validation {
    condition     = var.fork_max_vcpus >= 1 && var.fork_max_vcpus == floor(var.fork_max_vcpus)
    error_message = "fork_max_vcpus must be a whole number of 1 or more."
  }
}

variable "fork_max_concurrent" {
  description = "With fork_prs: the live fork VMs of one repository. More fork jobs wait."
  type        = number
  default     = 4
  validation {
    condition     = var.fork_max_concurrent >= 1 && var.fork_max_concurrent == floor(var.fork_max_concurrent)
    error_message = "fork_max_concurrent must be a whole number of 1 or more."
  }
}

variable "fork_max_run_minutes" {
  description = "With fork_prs: the run limit of a fork VM, in minutes. Google deletes the VM at the limit."
  type        = number
  default     = 60
  validation {
    condition     = var.fork_max_run_minutes >= 1 && var.fork_max_run_minutes == floor(var.fork_max_run_minutes)
    error_message = "fork_max_run_minutes must be a whole number of 1 or more."
  }
}

variable "fork_egress_allow" {
  description = "With fork_prs: more hosts for the egress allow list of fork jobs: host (ports 80 and 443), *.domain or host:port. The value of strict_egress_allow does not apply to fork jobs, because it can name internal hosts."
  type        = list(string)
  default     = []
}

variable "repo_service_accounts" {
  description = "Service account per repo (\"owner/repo\" or \"owner/*\" to SA email). Only this map assigns accounts; workflows and repo configs cannot. With runner_scope \"org\", use \"owner/*\" only; with \"auto\", \"owner/repo\" applies to personal accounts only. See https://jobvm.dev/docs/cloud-access."
  type        = map(string)
  default     = {}
  validation {
    condition     = alltrue([for k in keys(var.repo_service_accounts) : can(regex("^[A-Za-z0-9_.-]+/([A-Za-z0-9_.-]+|[*])$", k))])
    error_message = "Each repo_service_accounts key must be \"owner/repo\" or \"owner/*\"."
  }
  validation {
    condition     = alltrue([for v in values(var.repo_service_accounts) : can(regex("^[^@\\s]+@[a-z0-9-]+[.]iam[.]gserviceaccount[.]com$", v))])
    error_message = "Each repo_service_accounts value must be a user-managed service account e-mail (NAME@PROJECT.iam.gserviceaccount.com)."
  }
}

variable "repo_service_accounts_grant_roles" {
  description = "Grant repo_service_accounts the VM agent roles (log, metric and trace writers, boot bundle and mirror read, Docker cache writer, collector secrets). false: grant them yourself (doctor check gcp.repo-sa)."
  type        = bool
  default     = true
}

variable "image_x64" {
  description = "The runner image (or image family) for x64 VMs. Empty: the public JobVM image family (release.tf) when the release of jobvm_version at release_base_url has runner-images.json, else stock Ubuntu 24.04 (projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-amd64)."
  type        = string
  default     = ""
}

variable "image_arm64" {
  description = "The runner image (or image family) for arm64 VMs. Empty: the public JobVM image family (release.tf) when the release of jobvm_version at release_base_url has runner-images.json, else stock Ubuntu 24.04 (projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-arm64)."
  type        = string
  default     = ""
}

variable "runner_version" {
  description = "The actions/runner version that the agent installs when the image does not have it."
  type        = string
  default     = "2.338.2"
}

variable "github_host" {
  description = "GitHub host: github.com (default), a GHES 3.10+ host (for example ghe.example.com), or SUBDOMAIN.ghe.com. Derives API, web and App manifest URLs. The transparent cache is off on GHES and GHE.com."
  type        = string
  default     = "github.com"
  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9.]*[a-z0-9])?(:[0-9]{1,5})?$", lower(var.github_host))) && !startswith(lower(var.github_host), "api.")
    error_message = "github_host must be a host name without https:// and without a path, for example ghe.example.com or octocorp.ghe.com (not the API host)."
  }
}

variable "runner_download_url" {
  description = "The folder of the actions/runner release files, for an image without the runner. The agent downloads URL/vVERSION/actions-runner-linux-ARCH-VERSION.tar.gz. Empty: https://github.com/actions/runner/releases/download. Set a mirror for a GHES instance without internet access."
  type        = string
  default     = ""
  validation {
    condition     = var.runner_download_url == "" || can(regex("^https?://[^/?#]+(/[^?#]*)?$", var.runner_download_url))
    error_message = "runner_download_url must be an http(s) folder URL without a query, or empty."
  }
}

variable "subnet_cidr" {
  description = "The IP range of the runner subnet."
  type        = string
  default     = "10.64.0.0/16"
}

variable "external_ip" {
  description = "Deprecated: use egress = \"external_ip\". Give each runner VM an external IP."
  type        = bool
  default     = false
}

variable "existing_subnetwork" {
  description = "An existing subnet for the runner VMs, as projects/P/regions/R/subnetworks/S. A Shared VPC subnet is allowed. Null means the module creates a VPC and a subnet. The subnet needs Private Google Access for the cache bucket when egress is not nat or external_ip."
  type        = string
  default     = null
}

variable "egress" {
  description = "How VMs reach GitHub: external_ip (no inbound), nat, managed_proxy (2 fixed IPs), self_nat (NAT VMs, fixed IPs), proxy (http_proxy), existing. Fixed IPs appear in egress_ips. Null: external_ip (new VPC) or existing (existing subnet). See https://jobvm.dev/docs/egress."
  type        = string
  default     = null
  validation {
    condition     = var.egress == null || contains(["nat", "external_ip", "managed_proxy", "self_nat", "proxy", "existing"], coalesce(var.egress, "nat"))
    error_message = "egress must be external_ip, nat, managed_proxy, self_nat, proxy or existing."
  }
}

variable "private_egress" {
  description = "Egress for private=true jobs when egress is external_ip. self_nat: creates regional NAT VMs; private jobs get no external IP and use the region route tag. Null: private jobs fail fast. Other egress modes ignore this setting. See https://jobvm.dev/docs/egress."
  type        = string
  default     = null
  validation {
    condition     = var.private_egress == null || var.private_egress == "self_nat"
    error_message = "private_egress must be null or self_nat."
  }
}

variable "http_proxy" {
  description = "The HTTP proxy URL for egress = proxy, for example http://10.0.0.5:3128. The runner, Docker, apt and the cache server use it. Job steps can read a password in this URL (https://jobvm.dev/docs/egress)."
  type        = string
  default     = ""
  validation {
    condition     = var.egress != "proxy" || can(regex("^https?://", var.http_proxy))
    error_message = "egress = proxy needs http_proxy, for example http://10.0.0.5:3128."
  }
  validation {
    condition     = var.egress != "proxy" || !can(regex("^https://", var.http_proxy)) || (var.strict_egress != "allowlist" && !var.fork_prs)
    error_message = "strict_egress = allowlist and fork_prs = true need an http:// URL in http_proxy: the egress proxy on the VM does not speak TLS to the install proxy."
  }
}

variable "no_proxy" {
  description = "Extra hosts that skip the proxy (comma-separated). Localhost and the metadata server always skip it. With managed_proxy, .googleapis.com also skips it (Private Google Access)."
  type        = string
  default     = ""
}

variable "network_tags" {
  description = "Network tags on runner VMs. Use them in your firewall rules."
  type        = list(string)
  default     = ["jobvm-runner"]
}

variable "grant_subnet_access" {
  description = "Grant the controller roles/compute.networkUser on the existing subnet. Needs IAM rights in the subnet project (the host project for Shared VPC)."
  type        = bool
  default     = false
}

variable "nat_ip_count" {
  description = "Number of static egress IPs for Cloud NAT. 0 means automatic IPs."
  type        = number
  default     = 0
  validation {
    condition     = var.nat_ip_count >= 0 && floor(var.nat_ip_count) == var.nat_ip_count
    error_message = "nat_ip_count must be a whole number, 0 or more."
  }
}

variable "enable_cache" {
  description = "Create a GCS bucket for the transparent actions/cache."
  type        = bool
  default     = true
}

variable "cache_mode" {
  description = "auto: all jobs use the JobVM cache (extras=no-cache disables it). opt-in: only jobs with extras=cache or extras=s3-cache use it. Disabled jobs use the GitHub cache. Use enable_cache = false to remove the bucket. See https://jobvm.dev/docs/cache."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "opt-in"], var.cache_mode)
    error_message = "cache_mode must be auto or opt-in."
  }
}

variable "cache_keyless" {
  description = "true: runner SA has no bucket access; the controller checks VM and runtime tokens and signs per-object URLs. false: rollback direct mode, granting the runner SA storage.objectUser on the bucket. Needs a keyless-capable cache bundle. See https://jobvm.dev/docs/security."
  type        = bool
  default     = true
}

variable "cache_gcs_grpc" {
  description = "Use Cloud Storage gRPC (DirectPath in bucket region) for cache I/O. Applies only when cache_keyless = false and the bundle includes jobvm_grpc; otherwise it logs a warning and uses JSON. See https://jobvm.dev/docs/cache."
  type        = bool
  default     = false
}

variable "cache_archive_ram" {
  description = "Write actions/cache save archives to RAM (tmpfs) when they fit, on VMs with cache_archive_ram_min_mib or more and no local SSD or extras=tmpfs. Override per job with JOBVM_ARCHIVE_RAM=on or off. See https://jobvm.dev/docs/cache."
  type        = bool
  default     = true
}

variable "cache_archive_ram_min_mib" {
  description = "The minimum RAM of a VM in MiB for the archive in RAM (cache_archive_ram). The agent rounds MemTotal up to a full GiB, so an 8 GiB VM passes 8192. On a smaller VM the archive goes to the disk, and the save log tells the reason. The RAM path gives no gain on VMs with 4 GiB or less. 0: no minimum."
  type        = number
  default     = 8192
  validation {
    condition     = var.cache_archive_ram_min_mib >= 0 && var.cache_archive_ram_min_mib <= 4194304 && floor(var.cache_archive_ram_min_mib) == var.cache_archive_ram_min_mib
    error_message = "cache_archive_ram_min_mib must be a whole number from 0 to 4194304 (MiB)."
  }
}

variable "build_caches" {
  description = "Build tool remote caches (bazel, gradle, turbo, nx, sccache, go, ccache), sharing the cache bucket and branch scopes. [] disables all; extras=no-build-cache disables per job. go and ccache are opt-in via extras=go-cache or extras=ccache. See https://jobvm.dev/docs/build-caches."
  type        = list(string)
  default     = ["bazel", "gradle", "turbo", "nx", "sccache"]
  validation {
    condition     = alltrue([for t in var.build_caches : contains(["bazel", "gradle", "turbo", "nx", "sccache", "go", "ccache"], t)])
    error_message = "build_caches items must be bazel, gradle, turbo, nx, sccache, go or ccache."
  }
}

variable "git_cache" {
  description = "Restore a default-branch git mirror from the cache bucket so actions/checkout downloads only new objects. Default-branch fetch-depth: 0 jobs write it at most daily. Disable per job with extras=no-git-cache. Needs enable_cache."
  type        = bool
  default     = true
}

variable "git_cache_max_mib" {
  description = "Size limit of one git mirror in MiB. A larger mirror is not written. Each VM of the repository downloads the full mirror, so a high limit costs disk and network time on each VM."
  type        = number
  default     = 2048
  validation {
    condition     = var.git_cache_max_mib >= 1 && var.git_cache_max_mib <= 65536
    error_message = "git_cache_max_mib must be 1 to 65536."
  }
}

variable "git_cache_restore_check" {
  description = "Verify git mirror packs (index-pack, fsck --connectivity-only) on restore. false skips them: a default-branch job can plant a crafted .idx to swap commit content for all branches. Use false only when you trust all default-branch code. Tar link/device checks stay on."
  type        = bool
  default     = true
}

variable "git_cache_restore_max_mib" {
  description = "Max git mirror size in MiB to restore; larger mirrors fall back to a full GitHub checkout. 0: no limit. Does not limit writes (see git_cache_max_mib)."
  type        = number
  default     = 1024
  validation {
    condition     = var.git_cache_restore_max_mib >= 0 && var.git_cache_restore_max_mib <= 65536 && floor(var.git_cache_restore_max_mib) == var.git_cache_restore_max_mib
    error_message = "git_cache_restore_max_mib must be a whole number from 0 to 65536 (MiB)."
  }
}

variable "cache_retention_days" {
  description = "Delete cache objects this number of days after the save. Used only when cache_expire_after_last_access_days = 0; else cache_max_age_days is the age limit."
  type        = number
  default     = 7
  validation {
    condition     = var.cache_retention_days >= 1 && floor(var.cache_retention_days) == var.cache_retention_days
    error_message = "cache_retention_days must be a whole number, 1 or more. The age rule 0 deletes each cache object at once."
  }
}

variable "cache_expire_after_last_access_days" {
  description = "Delete cache entries unused for this many days (restore hits refresh customTime at most daily, 1 Class A op; build caches and git mirrors only at save). 0: use cache_retention_days. See https://jobvm.dev/docs/cache."
  type        = number
  default     = 7
  validation {
    condition     = var.cache_expire_after_last_access_days >= 0 && floor(var.cache_expire_after_last_access_days) == var.cache_expire_after_last_access_days
    error_message = "cache_expire_after_last_access_days must be a whole number, 0 or more."
  }
}

variable "cache_max_age_days" {
  description = "With cache_expire_after_last_access_days > 0: the hard age limit. The bucket deletes each cache object this number of days after the save, also when jobs restore it each day. It must be at least cache_expire_after_last_access_days."
  type        = number
  default     = 30
  validation {
    condition     = var.cache_max_age_days >= 1 && floor(var.cache_max_age_days) == var.cache_max_age_days
    error_message = "cache_max_age_days must be a whole number, 1 or more."
  }
}

variable "enable_iap_ssh" {
  description = "Allow SSH to runner VMs through IAP (for debugging)."
  type        = bool
  default     = false
}

variable "enable_ssh_label" {
  description = "Allow SSH through IAP to the VMs of jobs with the label key ssh=true (network tag jobvm-ssh). Default false: no SSH rule; a job with ssh=true runs, but nobody can connect, and the label debug= (pause on failure) is ignored. Users also need IAM roles; see https://jobvm.dev/docs/security."
  type        = bool
  default     = false
}

variable "fail_fast" {
  description = "Fail unrunnable jobs (bad label, image, machine or size limit) fast using a small spot VM (e2-small, 10 min limit) that reports the reason. false: jobs wait in the queue until GitHub cancels them (24 h)."
  type        = bool
  default     = true
}

variable "runson_labels" {
  description = "Take jobs with RunsOn labels (runs-on=ID/... and runs-on/...) as JobVM jobs. Default false: a test install next to a live RunsOn install does not take its jobs. jobvm migrate sets it to true when the workflows have RunsOn labels."
  type        = bool
  default     = false
}

variable "plain_labels" {
  description = "Map plain labels to JobVM specs (for example { dependabot = \"cpu=2/ram=8\" }). For CodeQL default setup, use a scale_set fleet named code-scanning. Cannot be jobvm, runs-on, self-hosted, OS, arch, ubuntu-* or a fleet name."
  type        = map(string)
  default     = {}
}

variable "wait_check_run" {
  description = "Post a neutral GitHub check after jobs wait 3 min or more (or are refused as public), explaining the cause (redacted on public repos). Needs App permission Checks: read and write. Uses at most 600 GitHub API calls per hour."
  type        = bool
  default     = false
}

variable "repo_config" {
  description = "Read the repository config .github/jobvm.yml, else .github/runs-on.yml (RunsOn format), for a job that names a runner, image or pool that the install does not define. The GitHub App needs the permission Contents: read; without it, jobs use their labels only."
  type        = bool
  default     = true
}

variable "repo_config_scripts" {
  description = "Allow repo config preinstall and prerun scripts (run as root with the VM SA, even under isolation=strict). Anyone who can push to the default branch of any App repo can run root code. Enable only if you trust all writers. false: fail such jobs."
  type        = bool
  default     = false
}

variable "repo_config_limits" {
  description = "Limits on repo config runners and images (0 or [] means no limit; families supports \"c3*\" prefixes). Fixed values over a limit fail; range highs are clamped. null: apply job label checks only."
  type = object({
    max_cpu     = optional(number, 0)
    max_ram_gb  = optional(number, 0)
    max_disk_gb = optional(number, 0)
    max_hours   = optional(number, 0)
    families    = optional(list(string), [])
    allow_gpu   = optional(bool, false)
  })
  default = null
}

variable "idle_limit" {
  description = "The janitor deletes a runner VM that has no busy runner after this time. At least 5m: a new VM needs this time to register its runner. The controller uses 15m for a lower value."
  type        = string
  default     = "15m"
  validation {
    condition = can(regex("^([0-9]+(h|ms|m|s))+$", var.idle_limit)) && try(sum([
      for p in regexall("([0-9]+)(h|ms|m|s)", var.idle_limit) : tonumber(p[0]) * lookup({ h = 3600, m = 60, s = 1, ms = 0.001 }, p[1])
    ]) >= 300, false)
    error_message = "idle_limit must be a Go duration such as 15m or 1h, of 5m or more."
  }
}

variable "free_runner_stop_after" {
  description = "Stop an unused swapped (free) runner and delete its VM after this duration (max 9m; \"0\" waits until idle_limit). Uses 1 delayed task per free runner and up to 3 GitHub calls if still free. Busy runners stay online."
  type        = string
  default     = "2m"
  validation {
    condition = var.free_runner_stop_after == "0" || (can(regex("^([0-9]+(m|s))+$", var.free_runner_stop_after)) && try(sum([
      for p in regexall("([0-9]+)(m|s)", var.free_runner_stop_after) : tonumber(p[0]) * lookup({ m = 60, s = 1 }, p[1])
    ]) <= 540, false))
    error_message = "free_runner_stop_after must be \"0\" or a Go duration such as 2m or 90s, of 9m or less."
  }
}

variable "swap_new_runner_delay" {
  description = "Preview: delay before launching a swap replacement runner (-a2+), then re-check job status to avoid extra runners (max 60s; \"0\" disables). Trade-off: lost-runner jobs wait longer."
  type        = string
  default     = "0"
  validation {
    condition = var.swap_new_runner_delay == "0" || (can(regex("^([0-9]+(m|s))+$", var.swap_new_runner_delay)) && try(sum([
      for p in regexall("([0-9]+)(m|s)", var.swap_new_runner_delay) : tonumber(p[0]) * lookup({ m = 60, s = 1 }, p[1])
    ]) <= 60, false))
    error_message = "swap_new_runner_delay must be \"0\" or a Go duration such as 20s, of 60s or less."
  }
}

variable "lost_vm_check_schedule" {
  description = "UTC cron schedule to check stopped job VMs and lost-webhook queued jobs. Empty disables it (the 10 min janitor still runs both). Cost: 1 GCE list call per run, 1-2 GitHub calls per stopped VM, up to 720 scan calls/hour with the janitor."
  type        = string
  default     = "* * * * *"
}

variable "sticky_save_gap" {
  description = "Sticky disks: the shortest time between the starts of two saves of one key (https://jobvm.dev/docs/sticky-disks, Save frequency). \"0s\": no gap."
  type        = string
  default     = "15m"
}

variable "sticky_max_saves" {
  description = "Sticky disks: the largest number of saves (disk images) of the install in flight at one time. 0: no limit. Keep it well below the project quota IMAGES."
  type        = number
  default     = 20
  validation {
    condition     = var.sticky_max_saves >= 0 && floor(var.sticky_max_saves) == var.sticky_max_saves
    error_message = "sticky_max_saves must be a whole number, 0 or more."
  }
}

variable "sticky_branch_lineages" {
  description = "Sticky disks: give push and workflow_dispatch jobs per-branch lineages (fallback to default branch). Each active branch uses up to 2 warm IMAGES quota slots. false: default branch only. See https://jobvm.dev/docs/sticky-disks."
  type        = bool
  default     = false
}

variable "sticky_save_always" {
  description = "Sticky disks: allow sticky-save=always to save after failed jobs (never cancelled, preempted or timed-out jobs). false: save on success only. See https://jobvm.dev/docs/sticky-disks."
  type        = bool
  default     = false
}

variable "sticky_max_repo_gb" {
  description = "Sticky disks: max stored image GiB per repo. Deletes oldest images after saves and janitor sweeps; oversized new images are deleted at once. 0: no limit. See https://jobvm.dev/docs/sticky-disks."
  type        = number
  default     = 0
  validation {
    condition     = var.sticky_max_repo_gb >= 0 && floor(var.sticky_max_repo_gb) == var.sticky_max_repo_gb
    error_message = "sticky_max_repo_gb must be a whole number, 0 or more."
  }
}

variable "sticky_unused_days" {
  description = "Sticky disks: delete the saved images of a key when no job saved or restored the key for this number of days (https://jobvm.dev/docs/sticky-disks). A restore updates the last-used label of the image at most once every 6 hours. 0: off."
  type        = number
  default     = 0
  validation {
    condition     = var.sticky_unused_days >= 0 && floor(var.sticky_unused_days) == var.sticky_unused_days
    error_message = "sticky_unused_days must be a whole number, 0 or more."
  }
}

variable "cache_bundle_version" {
  description = "The version folder of the jobvm-cache bundle in the artifacts bucket (jobvm-cache/VERSION/). Empty: jobvm_version. Set it only for a test bundle."
  type        = string
  default     = ""
}

variable "default_isolation" {
  description = "\"standard\": jobs can use the runner service account, sudo and Docker. \"strict\": the runner user gets no metadata server, no sudo and no Docker. A job can choose with the label isolation=strict|standard."
  type        = string
  default     = "standard"
  validation {
    condition     = contains(["standard", "strict"], var.default_isolation)
    error_message = "default_isolation must be standard or strict."
  }
}

variable "isolation_lock" {
  description = "True: a job label or a runner cannot ask for less isolation than default_isolation (isolation=standard with default_isolation = \"strict\" fails the job with the reason). False: a job can choose."
  type        = bool
  default     = false
}

variable "strict_egress" {
  description = "Strict-isolation egress: \"open\" (all hosts, no metadata) or \"allowlist\" (GitHub, mirrors and strict_egress_allow only). Ignored in standard isolation. See https://jobvm.dev/docs/security."
  type        = string
  default     = "open"
  validation {
    condition     = contains(["open", "allowlist"], var.strict_egress)
    error_message = "strict_egress must be open or allowlist."
  }
}

variable "strict_egress_allow" {
  description = "More hosts for strict_egress = \"allowlist\": host (ports 80 and 443), *.domain (each subdomain) or host:port. Example: [\"pypi.org\", \"files.pythonhosted.org\", \"*.docker.io\"]."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for h in var.strict_egress_allow : can(regex("^(\\*\\.)?[A-Za-z0-9.-]+(:[0-9]{1,5})?$", h))])
    error_message = "Each strict_egress_allow entry must be host, *.domain or host:port."
  }
}

variable "cache_bind_write_ref" {
  description = "true: cache writes bind to the job ref (pull_request_target, fork PRs and scale sets are read-only). false: any valid runtime token decides write scope. See https://jobvm.dev/docs/security."
  type        = bool
  default     = true
}

variable "org_scope_cache" {
  description = "Allow cache in org scope. Risk: GitHub can assign a VM to another repo in the org, which then reads and writes the webhook repo cache. false: disable cache in org scope."
  type        = bool
  default     = false
}

# --- Fleets (see fleets.tf) -------------------------------------------------

variable "runner_presets" {
  description = "Named runner presets. A job selects one with jobvm/runner=NAME. labels is a label spec, for example \"cpu=4/ram=16/family=n2d\". A job cannot override the locked keys (\"*\" locks all). The built-in presets (1cpu-linux-x64 to 64cpu-linux-arm64, the RunsOn names) exist also without this variable."
  type = map(object({
    labels = string
    locked = optional(list(string), [])
    pool = optional(object({
      size          = number
      mode          = optional(string) # suspend, stop or hot; null: stop for a spot pool, else suspend
      spot          = optional(bool, false)
      timezone      = optional(string, "")
      schedule      = optional(list(object({ cron = string, size = number })), [])
      policy        = optional(string) # static or predictive; null: var.pool_policy
      max_usd_month = optional(number, 0)
      forge         = optional(string) # github (default) or gitlab (preview; needs gitlab.launch = true)
    }))
  }))
  default = {}
  validation {
    condition     = alltrue([for p in values(var.runner_presets) : p.pool == null ? true : (p.pool.policy == null ? true : contains(["static", "predictive"], p.pool.policy)) && (p.pool.forge == null ? true : contains(["github", "gitlab"], p.pool.forge)) && p.pool.max_usd_month >= 0])
    error_message = "A preset pool policy must be static or predictive, forge must be github or gitlab, and max_usd_month must not be negative."
  }
}

variable "pool_policy" {
  description = "Default warm pool sizing policy: static (size and schedule) or predictive (P90 burst forecast by hour of week, capped by size or schedule; static until 1 week of history). max_usd_month caps both."
  type        = string
  default     = "static"
  validation {
    condition     = contains(["static", "predictive"], var.pool_policy)
    error_message = "pool_policy must be static or predictive."
  }
}

variable "pool_default" {
  description = "Default hot pool (off by default). Keeps 1-2 VMs (default spot) hot for labels (or top 14-day label) during hours (for example 8-18) and cron days (1-5) in timezone; 0 outside. max_usd_month caps idle cost (0: none). About 13 USD/mo for 1 spot c4d-standard-2 (8-18, Mon-Fri)."
  type = object({
    enabled       = optional(bool, false)
    size          = optional(number, 1)
    labels        = optional(string, "")
    timezone      = optional(string, "UTC")
    hours         = optional(string, "8-18")
    days          = optional(string, "1-5")
    spot          = optional(bool, true)
    max_usd_month = optional(number, 0)
  })
  default = {}
  validation {
    condition     = contains([1, 2], var.pool_default.size)
    error_message = "pool_default.size must be 1 or 2."
  }
  validation {
    condition     = can(regex("^([0-9]|1[0-9]|2[0-3])-([1-9]|1[0-9]|2[0-4])$", var.pool_default.hours)) && try(tonumber(split("-", var.pool_default.hours)[0]) < tonumber(split("-", var.pool_default.hours)[1]), false)
    error_message = "pool_default.hours must be START-END in whole hours, with 0 <= START < END <= 24, for example 8-18."
  }
  validation {
    condition     = can(regex("^[0-7*][0-7*,/-]*$", var.pool_default.days))
    error_message = "pool_default.days must be a cron day-of-week field with the days 0 to 7, for example 1-5."
  }
  validation {
    condition     = var.pool_default.max_usd_month >= 0
    error_message = "pool_default.max_usd_month must not be negative."
  }
}

variable "fleets" {
  description = "Fleets: a preset plus limits. A job selects one with jobvm/fleet=NAME, or with runs-on: NAME when scale_set is true (pull intake). max_vms 0 means no limit. allowed_repos entries are owner/repo or owner/*."
  type = map(object({
    runner  = optional(string, "")
    labels  = optional(string, "")
    locked  = optional(list(string), [])
    max_vms = optional(number, 0)
    pool = optional(object({
      size          = number
      mode          = optional(string) # null: stop for a spot pool, else suspend
      spot          = optional(bool, false)
      timezone      = optional(string, "")
      schedule      = optional(list(object({ cron = string, size = number })), [])
      policy        = optional(string) # static or predictive; null: var.pool_policy
      max_usd_month = optional(number, 0)
      forge         = optional(string) # github (default) or gitlab (preview; needs gitlab.launch = true)
    }))
    scale_set     = optional(bool, false)
    scale_set_url = optional(string, "")
    runner_group  = optional(string, "")
    allowed_repos = optional(list(string), [])
  }))
  default = {}
  validation {
    condition     = alltrue([for p in values(var.fleets) : p.pool == null ? true : (p.pool.policy == null ? true : contains(["static", "predictive"], p.pool.policy)) && (p.pool.forge == null ? true : contains(["github", "gitlab"], p.pool.forge)) && p.pool.max_usd_month >= 0])
    error_message = "A fleet pool policy must be static or predictive, forge must be github or gitlab, and max_usd_month must not be negative."
  }
}

variable "worker_pools" {
  description = "External jobvm-worker pools (times in s). token_secret holds the SHA-256 hex hash of the pool token (reloaded every 30 s). allowed_repos limits repos ([] = all); set it for process-provider pools because jobs can read the token. labeled_only is not a security control."
  type = list(object({
    name              = string
    token_secret      = string
    order             = optional(number, 0)
    max_cpu           = optional(number, 0)
    max_ram_gb        = optional(number, 0)
    arch              = optional(list(string), ["x64"])
    images            = optional(list(string), [])
    gpu               = optional(bool, false)
    overflow_after    = optional(number, 0)
    labeled_only      = optional(bool, false)
    allowed_repos     = optional(list(string), [])
    claim_timeout     = optional(number, 30)
    lease             = optional(number, 600)
    heartbeat_timeout = optional(number, 60)
  }))
  default = []
  validation {
    condition     = alltrue([for p in var.worker_pools : can(regex("^[a-z0-9][a-z0-9-]{0,39}$", p.name)) && p.name != "cloud"])
    error_message = "A worker pool name must match ^[a-z0-9][a-z0-9-]{0,39}$ and must not be cloud."
  }
  validation {
    condition     = length(distinct([for p in var.worker_pools : p.name])) == length(var.worker_pools)
    error_message = "Two worker pools have the same name."
  }
  validation {
    condition     = alltrue(flatten([for p in var.worker_pools : [for r in p.allowed_repos : can(regex("^[A-Za-z0-9][A-Za-z0-9-]{0,38}/([A-Za-z0-9_.-]{1,100}|[*])$", r))]]))
    error_message = "A worker pool allowed_repos entry must be owner/repo or owner/*."
  }
  validation {
    condition     = alltrue([for p in var.worker_pools : p.overflow_after >= 0 && p.overflow_after <= 1800])
    error_message = "overflow_after must be 0 to 1800 seconds."
  }
}

variable "spot_strategy" {
  description = "The default spot strategy for jobs and fleets without spot=: spot-first, spot-only, on-demand, spot-short (spot when max-hours is 1 or less) or price-capacity."
  type        = string
  default     = "spot-first"
  validation {
    condition     = contains(["spot-first", "spot-only", "on-demand", "spot-short", "price-capacity"], var.spot_strategy)
    error_message = "spot_strategy must be spot-first, spot-only, on-demand, spot-short or price-capacity."
  }
}

variable "optimize_default" {
  description = "Auto mode: the goal of a job without optimize= and without spot=: cost, speed, availability or balanced. Empty: no auto mode; the spot strategy orders the plan."
  type        = string
  default     = ""
  validation {
    condition     = contains(["", "cost", "speed", "availability", "balanced"], var.optimize_default)
    error_message = "optimize_default must be empty, cost, speed, availability or balanced."
  }
}

variable "cpu_auto_max" {
  description = "The highest vCPU count that the label cpu=auto picks from the measured CPU use of a job. 0: 16. max_vcpus, a cpu= range and a repository limit also bound it."
  type        = number
  default     = 0
  validation {
    condition     = var.cpu_auto_max >= 0 && var.cpu_auto_max <= 416 && floor(var.cpu_auto_max) == var.cpu_auto_max
    error_message = "cpu_auto_max must be a whole number from 0 to 416."
  }
}

variable "disk_default" {
  description = "Default boot disk class: standard or balanced (family default: pd-balanced or hyperdisk-balanced), ssd (pd-ssd), or fast (local SSD, else Hyperdisk with disk_fast_* on Hyperdisk-only families, else pd-ssd). See https://jobvm.dev/docs/cost."
  type        = string
  default     = "standard"
  validation {
    condition     = contains(["standard", "balanced", "ssd", "fast"], var.disk_default)
    error_message = "disk_default must be standard, balanced, ssd or fast."
  }
}

variable "disk_fast_iops" {
  description = "The provisioned IOPS of the Hyperdisk Balanced boot disk of disk=fast on a shape without a local SSD (https://jobvm.dev/docs/cost, Disk). 0 means 15000. The IOPS above 3000 cost about 0.005 USD per IOPS-month. More IOPS help only parallel I/O: at queue depth 1 the network latency is the limit."
  type        = number
  default     = 0
  validation {
    condition     = var.disk_fast_iops == 0 || (var.disk_fast_iops >= 3000 && var.disk_fast_iops <= 160000 && floor(var.disk_fast_iops) == var.disk_fast_iops)
    error_message = "disk_fast_iops must be 0 or a whole number from 3000 to 160000."
  }
}

variable "disk_fast_mbps" {
  description = "Hyperdisk Balanced throughput (MiB/s) for disk=fast without local SSD. 0: 400. Above 140 MiB/s costs about 0.04 USD/MiB/s-mo. Must be IOPS/256 to IOPS/4. See https://jobvm.dev/docs/cost."
  type        = number
  default     = 0
  validation {
    condition     = var.disk_fast_mbps == 0 || (var.disk_fast_mbps >= 140 && var.disk_fast_mbps <= 2400 && floor(var.disk_fast_mbps) == var.disk_fast_mbps)
    error_message = "disk_fast_mbps must be 0 or a whole number from 140 to 2400."
  }
}

variable "disk_default_iops" {
  description = "Hyperdisk Balanced IOPS for non-fast disks. Both 0: Google auto-sizes (75 GB is billed above 3000 IOPS and 140 MiB/s). Set 3000 (with disk_default_mbps = 140) for free tier only. 0 with mbps set means 3000. See https://jobvm.dev/docs/cost."
  type        = number
  default     = 0
  validation {
    condition     = var.disk_default_iops == 0 || (var.disk_default_iops >= 3000 && var.disk_default_iops <= 160000 && floor(var.disk_default_iops) == var.disk_default_iops)
    error_message = "disk_default_iops must be 0 or a whole number from 3000 to 160000."
  }
}

variable "disk_default_mbps" {
  description = "The provisioned throughput in MiB/s of the same disk as disk_default_iops (https://jobvm.dev/docs/cost, Disk). 0 for both settings: Google selects by the disk size. 0 with a value in disk_default_iops means 140, the part with no charge. It must be from IOPS / 256 to IOPS / 4."
  type        = number
  default     = 0
  validation {
    condition     = var.disk_default_mbps == 0 || (var.disk_default_mbps >= 140 && var.disk_default_mbps <= 2400 && floor(var.disk_default_mbps) == var.disk_default_mbps)
    error_message = "disk_default_mbps must be 0 or a whole number from 140 to 2400."
  }
  # The controller refuses these values at its start (machine.CheckDefault).
  validation {
    condition = (var.disk_default_iops == 0 && var.disk_default_mbps == 0) || (
      (var.disk_default_mbps == 0 ? 140 : var.disk_default_mbps) * 256 >= (var.disk_default_iops == 0 ? 3000 : var.disk_default_iops) &&
      (var.disk_default_mbps == 0 ? 140 : var.disk_default_mbps) * 4 <= (var.disk_default_iops == 0 ? 3000 : var.disk_default_iops)
    )
    error_message = "disk_default_mbps must be from disk_default_iops / 256 to disk_default_iops / 4. With one value 0, that value is 3000 IOPS or 140 MiB/s."
  }
}

variable "disk_default_gb" {
  description = "Default boot disk size in GB (0: 75 GB). Smaller values fit more jobs in regional disk quota (for example 500 GB default) with less space for Docker and caches. Image min_disk_gb takes priority. See https://jobvm.dev/docs/quotas."
  type        = number
  default     = 0
  validation {
    condition     = var.disk_default_gb == 0 || (var.disk_default_gb >= 10 && var.disk_default_gb <= 65536 && floor(var.disk_default_gb) == var.disk_default_gb)
    error_message = "disk_default_gb must be 0 or a whole number from 10 to 65536."
  }
}

variable "use_instance_templates" {
  description = "Create the runner VMs from instance templates that this module makes (one per arch). The templates hold the static VM settings; change them here. False means the controller builds the full VM request."
  type        = bool
  default     = true
}

variable "vm_labels" {
  description = "Extra GCE labels on each runner VM (in the instance templates). The labels that the controller sets per job win."
  type        = map(string)
  default     = {}
}

variable "vm_metadata" {
  description = "Extra metadata on each runner VM (in the instance templates). The controller keys win, except enable-oslogin and block-project-ssh-keys: set them here to change them."
  type        = map(string)
  default     = {}
}

variable "vm_secure_boot" {
  description = "Turn on Shielded VM Secure Boot on the runner VMs. Secure Boot blocks unsigned kernel modules, for example a GPU driver that a job builds. vTPM and integrity monitoring: see vm_vtpm."
  type        = bool
  default     = false
}

# The vTPM measurement: a boot time test of a VM with and without vTPM.
variable "vm_vtpm" {
  description = "Turn on the Shielded VM vTPM and integrity monitoring on the runner VMs. Off by default: the vTPM adds 2 to 3.5 s to each VM start, before the kernel starts (n2d, c3d, t2a and c4a). A runner VM runs one job and is then deleted; turn it on when a policy needs measured boot."
  type        = bool
  default     = false
}

variable "vm_zram" {
  description = "Compressed swap in RAM (zram) on the runner VMs. auto: on VMs with 8 GiB RAM or less, 50% of RAM. on: on each VM, 50% of RAM, not more than 8 GiB. off: no zram swap. 1 to 100: this percent of RAM on each VM."
  type        = string
  default     = "auto"
  validation {
    condition     = can(regex("^(auto|on|off|[1-9][0-9]?|100)$", var.vm_zram))
    error_message = "vm_zram must be auto, on, off or a percent from 1 to 100."
  }
}

variable "machine_fallback" {
  description = "Family fallback when no machine is named: auto tries default families cheapest-per-work first; off uses the first matching family only. Jobs with type=, family= or gpu= never fall back."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "off"], var.machine_fallback)
    error_message = "machine_fallback must be auto or off."
  }
}

variable "default_families_x64" {
  description = "Default x64 machine families (sorted by price per work; order matters only when machine_fallback = off). Empty uses the controller default (c4d, c3d, n2d, n2, t2d, c3)."
  type        = list(string)
  default     = ["c4d", "c3d", "n2d", "n2", "t2d", "c3"]
}

variable "default_families_arm64" {
  description = "Default arm64 machine families (sorted by price per work; order matters only when machine_fallback = off). Empty uses the controller default (n4a, c4a, t2a)."
  type        = list(string)
  default     = ["n4a", "c4a", "t2a"]
}

variable "spot_flip_threshold" {
  description = "Spot flip rule. One machine family in one region can get this many spot preemptions or stockouts within spot_flip_window. Then the controller uses on-demand for that family. 0 turns the rule off."
  type        = number
  default     = 3
  validation {
    condition     = var.spot_flip_threshold >= 0 && floor(var.spot_flip_threshold) == var.spot_flip_threshold
    error_message = "spot_flip_threshold must be a whole number, 0 or more."
  }
}

variable "spot_flip_window" {
  description = "Spot flip rule: the time window of the counted events, as a Go duration."
  type        = string
  default     = "15m"
}

variable "spot_flip_cooldown" {
  description = "Spot flip rule: how long a flipped family uses on-demand before it tries spot again, as a Go duration."
  type        = string
  default     = "30m"
}

variable "spot_retry" {
  description = "The VMs of a re-run after a spot preemption: on_demand uses on-demand VMs (a spot-only job stays spot); spot uses the spot strategy of the job again."
  type        = string
  default     = "on_demand"
  validation {
    condition     = contains(["on_demand", "spot"], var.spot_retry)
    error_message = "spot_retry must be on_demand or spot."
  }
}

variable "spot_max_attempts" {
  description = "The controller re-runs a job after a spot preemption only while the run attempt is below this number. 1 turns the automatic re-run off."
  type        = number
  default     = 3
  validation {
    condition     = var.spot_max_attempts >= 1 && floor(var.spot_max_attempts) == var.spot_max_attempts
    error_message = "spot_max_attempts must be a whole number, 1 or more."
  }
}

variable "deleted_runner_rerun" {
  description = "Re-run a job once if the controller deleted its runner mid-job (false by default to avoid repeating side effects like deploys). Respects retry=false and spot_max_attempts. See https://jobvm.dev/docs/runner-lifecycle."
  type        = bool
  default     = false
}

variable "spot_preemption_notice" {
  description = "Set 120 s spot preemption notice so the agent can stop jobs and save telemetry (adds up to 120 s billed runtime after preemption). false: GCE default (about 30 s). See https://jobvm.dev/docs/spot-notice."
  type        = bool
  default     = true
}

variable "spot_early_notice" {
  description = "Emit vm.preempt_notice early from guest attribute jobvm/preempt. Advisory only (guest-written); only the Google preemption record triggers a re-run. See https://jobvm.dev/docs/spot-notice."
  type        = bool
  default     = false
}

variable "insert_hedge_after" {
  description = "Start a hedged VM insert (other disk, zone or family) if the first stalls after this Go duration; delete the slower VM. \"0s\" disables. See https://jobvm.dev/docs/start-time."
  type        = string
  default     = "30s"
  validation {
    condition     = can(regex("^([0-9]+(ms|s|m))+$", var.insert_hedge_after))
    error_message = "insert_hedge_after must be a Go duration such as 30s, 1m or 0s."
  }
}

variable "regional_insert" {
  description = "Use one regional bulkInsert (ANY_SINGLE_ZONE) per machine type and model; sticky disks and zone= stay zonal. Off by default (slower than zonal inserts). See https://jobvm.dev/docs/start-time."
  type        = bool
  default     = false # measured slower than zonal; keep it off (https://jobvm.dev/docs/start-time)
}

variable "regional_hedge_after" {
  description = "With regional_insert = true, start hedged zonal inserts after this Go duration and delete the slower VM. \"0s\" disables. See https://jobvm.dev/docs/start-time."
  type        = string
  default     = "30s"
  validation {
    condition     = can(regex("^([0-9]+(ms|s|m))+$", var.regional_hedge_after))
    error_message = "regional_hedge_after must be a Go duration such as 30s, 1m or 0s."
  }
}

variable "image_warmup" {
  description = "Warm default and 4-day-used alias images per zone with a short-lived pd-balanced disk each image_warmup_minutes (skips Hyperdisk). Costs under 0.001 USD/disk; briefly uses SSD_TOTAL_GB quota. See https://jobvm.dev/docs/start-time."
  type        = bool
  default     = true
}

variable "image_warmup_minutes" {
  description = "With image_warmup = true: the time in minutes between two warm-ups of the same image versions. The effect of a warm-up ends after about 60 min, so keep it well below 60. 10 to 120."
  type        = number
  default     = 30
  validation {
    condition     = var.image_warmup_minutes >= 10 && var.image_warmup_minutes <= 120 && floor(var.image_warmup_minutes) == var.image_warmup_minutes
    error_message = "image_warmup_minutes must be a whole number from 10 to 120."
  }
}

variable "slow_start_failover" {
  description = "If a RUNNING VM stays offline past this Go duration, start a replacement in overflow_regions (unless region= or zone= is set) and avoid the slow zone for 30 min. \"0s\" disables; \"75s\" recommended. See https://jobvm.dev/docs/start-time."
  type        = string
  default     = "0s" # off by default; https://jobvm.dev/docs/start-time tells when to turn it on
  validation {
    condition     = can(regex("^([0-9]+(ms|s|m))+$", var.slow_start_failover))
    error_message = "slow_start_failover must be a Go duration such as 75s, 2m or 0s."
  }
}

variable "prestart" {
  description = "\"on\" starts VMs early for later workflow jobs after 3 matching past runs (billed until prestart_idle_limit if unused). \"off\" disables. See https://jobvm.dev/docs/start-time."
  type        = string
  default     = "off"
  validation {
    condition     = contains(["off", "on"], var.prestart)
    error_message = "prestart must be \"off\" or \"on\"."
  }
}

variable "prestart_idle_limit" {
  description = "The controller deletes a pre-start VM whose runner has no job after this time (the waste). The controller uses this value only when prestart is \"on\"."
  type        = string
  default     = "3m"
  validation {
    condition     = can(regex("^([0-9]+(ms|s|m))+$", var.prestart_idle_limit)) && var.prestart_idle_limit != "0s"
    error_message = "prestart_idle_limit must be a Go duration such as 3m or 90s, more than 0s."
  }
}

variable "prestart_max_per_run" {
  description = "The largest number of pre-start VMs for one workflow run. The controller uses this value only when prestart is \"on\"."
  type        = number
  default     = 4
  validation {
    condition     = var.prestart_max_per_run >= 1 && floor(var.prestart_max_per_run) == var.prestart_max_per_run
    error_message = "prestart_max_per_run must be a whole number, 1 or more."
  }
}

variable "prestart_max_vms" {
  description = "The largest number of pre-start VMs of the install at one time. The controller uses this value only when prestart is \"on\". The spend limits, max_vms and max_vcpus also apply to pre-start VMs."
  type        = number
  default     = 10
  validation {
    condition     = var.prestart_max_vms >= 1 && floor(var.prestart_max_vms) == var.prestart_max_vms
    error_message = "prestart_max_vms must be a whole number, 1 or more."
  }
}

variable "billing_export_dataset" {
  description = "Optional BigQuery dataset ID for the Cloud Billing export, for example jobvm_billing. Terraform creates the dataset only. Turn on the export in the billing account (Billing > Billing export > Detailed usage cost); jobvm doctor checks it."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^[A-Za-z0-9_]*$", var.billing_export_dataset)) && length(var.billing_export_dataset) <= 1024
    error_message = "billing_export_dataset must be a BigQuery dataset ID: letters, digits and underscores."
  }
}

variable "billing_export_location" {
  description = "The location of the billing export dataset. The detailed export works best in the US or EU multi-region."
  type        = string
  default     = "US"
}

variable "images" {
  description = "Image aliases for image=NAME: a path or { path, x64, arm64, min_disk_gb }. ubuntu24-full-* selects full; ubuntu26-full-* selects ubuntu26-full; ubuntu26-minimal-* selects ubuntu26; ubuntu24-slim-* selects slim; ubuntu26-slim-* selects ubuntu26-slim. arm64 IDs need arm64."
  type        = any
  default     = {}
  validation {
    condition = alltrue([
      for k, v in var.images : can(regex("^[a-z0-9][a-z0-9.-]{0,39}$", k)) && k != "default" && (
        can(regex("/", v)) ||
        try(length(setsubtract(keys(v), ["path", "x64", "arm64", "min_disk_gb"])) == 0 && length(keys(v)) > 0, false)
      )
    ])
    error_message = "images: each name is 1 to 40 of [a-z0-9.-] and not \"default\"; each value is an image path, or an object with the keys path, x64, arm64 and min_disk_gb."
  }
}

variable "allowed_image_paths" {
  description = "Raw image paths that a job may name with image=PATH, in addition to the aliases and the default images. An entry that ends in * allows a prefix. Empty (the default) allows aliases only: a raw path could boot any public image with the runner service account."
  type        = list(string)
  default     = []
}

variable "scale_set_url" {
  description = "The default GitHub URL where scale_set fleets register: https://github.com/ORG, https://github.com/ORG/REPO, or https://github.com/enterprises/ENTERPRISE."
  type        = string
  default     = ""
}

variable "scale_set_token_secret_id" {
  description = "Optional Secret Manager secret with a personal access token for scale sets. An enterprise scale set needs it: a classic token with the manage_runners:enterprise scope. Null uses the GitHub App (organization and repository scale sets)."
  type        = string
  default     = null
}

variable "tasks_queue_shards" {
  description = "Active Cloud Tasks launch queues (1-16; all 16 are created so lowering deletes none). Each queue sends about 1 task/s in bursts and costs nothing idle. Change when no jobs wait (4-queue legacy lookup applies)."
  type        = number
  default     = 16
  validation {
    condition     = var.tasks_queue_shards >= 1 && var.tasks_queue_shards <= 16 && floor(var.tasks_queue_shards) == var.tasks_queue_shards
    error_message = "tasks_queue_shards must be a whole number from 1 to 16."
  }
}

variable "tasks_completion_queue_shards" {
  description = "Active Cloud Tasks completion queues (1-16; all 16 are created so lowering deletes none). Isolates cleanup, swap, sticky, rerun and stop tasks from launch back-off. Change when no jobs run."
  type        = number
  default     = 2
  validation {
    condition     = var.tasks_completion_queue_shards >= 1 && var.tasks_completion_queue_shards <= 16 && floor(var.tasks_completion_queue_shards) == var.tasks_completion_queue_shards
    error_message = "tasks_completion_queue_shards must be a whole number from 1 to 16."
  }
}

variable "controller_min_instances" {
  description = "Warm Cloud Run controller instances (0-10). 0: scale to zero (cold starts add 1-4 s). 1-2 reduce burst latency; billed idle at about 9.86 USD/mo each (us-central1 list price, before free tier). See https://jobvm.dev/docs/cost."
  type        = number
  default     = 0
  validation {
    condition     = var.controller_min_instances >= 0 && var.controller_min_instances <= 10 && floor(var.controller_min_instances) == var.controller_min_instances
    error_message = "controller_min_instances must be a whole number from 0 to 10 (the max instances of the controller service)."
  }
}

variable "controller_extra_env" {
  description = "Extra env vars for controller and tasks services (for example JOBVM_QUEUED_SCAN_REPOS). Module-managed names, JOBVM_LICENSE* and secret names (*_SECRET, *_TOKEN, *_PASSWORD, *_KEY, *PRIVATE_KEY*) are refused: values are plain text in state and Cloud Run."
  type        = map(string)
  default     = {}
  validation {
    condition     = alltrue([for k in keys(var.controller_extra_env) : can(regex("^[A-Za-z_][A-Za-z0-9_]*$", k))])
    error_message = "Each key of controller_extra_env must be an environment variable name: letters, digits and _, not a digit first."
  }
  validation {
    condition     = alltrue([for k in keys(var.controller_extra_env) : !startswith(upper(k), "JOBVM_LICENSE")])
    error_message = "controller_extra_env cannot set a JOBVM_LICENSE* variable. Use license_id and the other license variables (https://jobvm.dev/docs/license)."
  }
  validation {
    condition     = alltrue([for k in keys(var.controller_extra_env) : !can(regex("(?i)(_SECRET|_TOKEN|_PASSWORD|_KEY)$|PRIVATE_KEY", k))])
    error_message = "controller_extra_env cannot hold a secret (a name that ends in _SECRET, _TOKEN, _PASSWORD or _KEY, or has PRIVATE_KEY in it). Its values are plain text in the Cloud Run service and in the Terraform state."
  }
  validation {
    condition     = alltrue([for k in keys(var.controller_extra_env) : !contains(["JOBVM_ROLE", "JOBVM_CONSOLE", "JOBVM_CONSOLE_IAP_URL"], upper(k))])
    error_message = "controller_extra_env cannot set JOBVM_ROLE, JOBVM_CONSOLE or JOBVM_CONSOLE_IAP_URL. Use tasks_service, enable_console or console_iap_members."
  }
}

variable "controller_startup_probe" {
  description = "Enable HTTP startup probe on /healthz/startup (240 s timeout) so Cloud Run routes traffic after warm-up. Set false only for older controller_image builds without /healthz/startup. See https://jobvm.dev/docs/architecture."
  type        = bool
  default     = true
}
