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
  default     = "1.4.0"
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
  description = "The GitHub App setup page (the setup_url output). auto: on until the first App exists, then off. on: also on after the first App, to add an App for more API rate limit. off: always off. The setup token is valid for 24 h after Terraform creates it. To get a new token, run terraform apply -replace='module.jobvm.random_password.setup_token[0]' (or tofu apply with OpenTofu). See https://jobvm.dev/docs/github-apps."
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
  description = "Run pull requests from forks on public repositories (opt-in). false: a fork pull request stays refused. true: a fork pull_request run of a repository in fork_prs_repos gets a fork VM: strict isolation, spot only, a size limit, a run limit, the forced egress allow list, no cache write, no secrets, no warm pool, a limit of concurrent VMs for each repository. Each job of such a repository also gets strict isolation. A pull_request_target run stays refused. Needs allowed_public_repos and fork_prs_repos. Read https://jobvm.dev/docs/security, \"Fork pull requests (opt-in)\" before you set it."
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
  description = "A service account per repository (https://jobvm.dev/docs/cloud-access). Key: \"owner/repo\" or \"owner/*\"; value: the e-mail of a service account that you create and give the cloud access of that repository. The VMs of these jobs run as that account instead of the runner service account. Only this map decides; a workflow or a repository config cannot choose an account. With organization runners (runner_scope \"org\"), only owner/* keys are allowed. With runner_scope \"auto\", an owner/repo key applies only to a personal account."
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
  description = "Grant each account of repo_service_accounts the roles that the JobVM agent needs on the VM. These are the log, metric (and trace) writer roles and read access to the boot bundles and the registry mirrors. They also include the Docker layer cache writer and the VM collector secrets. False: you grant them yourself (jobvm doctor check gcp.repo-sa)."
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
  description = "The GitHub of the install: github.com (the default), the host name of a GitHub Enterprise Server instance (for example ghe.example.com; GHES 3.10 or later), or a GHE.com subdomain (SUBDOMAIN.ghe.com). The controller builds the API, web and App manifest URLs from it. The transparent cache is off on GHES and GHE.com."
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
  description = "How runner VMs reach GitHub (https://jobvm.dev/docs/egress). external_ip: each VM gets an external IP and no inbound traffic. nat: Cloud NAT. managed_proxy: a proxy pair with two fixed egress IPs. self_nat: NAT VMs with fixed egress IPs in each region. The module creates the Cloud NAT, the proxy pair or the NAT VMs. The output egress_ips shows the fixed IPs. proxy: your proxy in http_proxy. existing: the network already has egress. Null means external_ip for a new network and existing for an existing subnet."
  type        = string
  default     = null
  validation {
    condition     = var.egress == null || contains(["nat", "external_ip", "managed_proxy", "self_nat", "proxy", "existing"], coalesce(var.egress, "nat"))
    error_message = "egress must be external_ip, nat, managed_proxy, self_nat, proxy or existing."
  }
}

variable "private_egress" {
  description = "The egress of jobs with the label private=true when egress is external_ip (https://jobvm.dev/docs/egress, \"Private jobs\"). self_nat: the module creates the NAT VMs of egress = self_nat in each region. A private job VM then gets no external IP, and it gets the route tag of its region. Other jobs keep their external IP. Null: none, and a private job then fails fast. Other egress modes give no VM an external IP and ignore this setting."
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
  description = "When a job uses the JobVM cache. auto: each job uses it, and the label extras=no-cache turns it off for one job. opt-in: only a job with the label extras=cache uses it (RunsOn: extras=s3-cache). Without the cache, the agent does not patch the runner, and actions/cache uses the GitHub cache. To remove the cache and its bucket from the install, set enable_cache = false. See https://jobvm.dev/docs/cache."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "opt-in"], var.cache_mode)
    error_message = "cache_mode must be auto or opt-in."
  }
}

variable "cache_keyless" {
  description = "Keyless cache: the runner service account gets no access to the cache bucket. For each cache operation, the controller checks the VM identity token and the runtime token of the job. Then the controller signs URLs for one object each. Set false for the old direct mode (a rollback). Then the runner service account has storage.objectUser on the bucket. The cache bundle must support the keyless mode. See https://jobvm.dev/docs/security."
  type        = bool
  default     = true
}

variable "cache_gcs_grpc" {
  description = "Feature flag: the cache server reads and writes the bucket with the Cloud Storage gRPC API. It uses Direct Connectivity (DirectPath) when the VM is in the bucket region. Only the direct mode (cache_keyless = false) uses this flag. Only a cache bundle that has the build tag jobvm_grpc has the client. With another bundle, the server logs a warning and uses the JSON API. See https://jobvm.dev/docs/cache, \"Throughput\"."
  type        = bool
  default     = false
}

variable "cache_archive_ram" {
  description = "Archive in RAM for the actions/cache save (https://jobvm.dev/docs/cache, \"Throughput\"). The tar wrapper of the agent writes the archive of a save to a tmpfs (/run/jobvm-archive) when it surely fits, not to the boot disk. It uses the RAM only on a VM with cache_archive_ram_min_mib or more, and not with a local SSD or extras=tmpfs. The default is true. false: the RAM path is off, and JOBVM_ARCHIVE_RAM=on in the job env turns it on for one job. JOBVM_ARCHIVE_RAM=off in the job env turns it off for one job."
  type        = bool
  default     = true
}

variable "cache_archive_ram_min_mib" {
  description = "The minimum RAM of a VM in MiB for the archive in RAM (cache_archive_ram). The agent rounds MemTotal up to a full GiB, so an 8 GiB VM passes 8192. On a smaller VM the archive goes to the disk, and the save log tells the reason. On GCE (2026-11-28) the RAM path gave no gain on VMs with 4 GiB or less. 0: no minimum."
  type        = number
  default     = 8192
  validation {
    condition     = var.cache_archive_ram_min_mib >= 0 && var.cache_archive_ram_min_mib <= 4194304 && floor(var.cache_archive_ram_min_mib) == var.cache_archive_ram_min_mib
    error_message = "cache_archive_ram_min_mib must be a whole number from 0 to 4194304 (MiB)."
  }
}

variable "build_caches" {
  description = "Remote caches for build tools on the cache server of each runner VM. They use the cache bucket and the same branch scopes as actions/cache. The tools are bazel, gradle, turbo, nx, sccache, go and ccache. The agent sets the client settings for each tool in this list. For sccache, it also sets RUSTC_WRAPPER when the image has sccache. The default does not include go (GOCACHEPROG, a packed cache) or ccache (a cold cache made a C build 20 s slower). A job adds them with the labels extras=go-cache and extras=ccache. The label extras=no-build-cache turns all off for one job. An empty list turns all off. See https://jobvm.dev/docs/build-caches."
  type        = list(string)
  default     = ["bazel", "gradle", "turbo", "nx", "sccache"]
  validation {
    condition     = alltrue([for t in var.build_caches : contains(["bazel", "gradle", "turbo", "nx", "sccache", "go", "ccache"], t)])
    error_message = "build_caches items must be bazel, gradle, turbo, nx, sccache, go or ccache."
  }
}

variable "git_cache" {
  description = "Git checkout cache: each runner VM restores a mirror of the default branch of the job repository from the cache bucket. An unchanged actions/checkout then downloads only the new objects from GitHub. A job on the default branch with a full-history checkout (fetch-depth: 0) writes the mirror, at most once a day. The label extras=no-git-cache turns it off for one job. Needs the cache (enable_cache)."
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
  description = "Pack check of the git cache restore on each runner VM. true (the default): the restore makes each .idx file of the mirror again with git index-pack and checks the refs with git fsck --connectivity-only. This takes time: on a test host (2026-12-19), 26 to 52 s for git/git (315 MiB), so a checkout that starts early often gets no mirror. false: no git index-pack and no git fsck; the restore uses the .idx files of the mirror as they are. Security trade-off: a job on the default branch writes the mirror. With false, such a job can put a crafted .idx into the mirror, and later jobs of all branches can then get other content for a known commit ID. Use false only when you trust all code that runs on the default branch. The tar entry check (no symbolic link, hard link or device), the file allow list and the own config stay on with false."
  type        = bool
  default     = true
}

variable "git_cache_restore_max_mib" {
  description = "Size limit in MiB of a git mirror that a runner VM restores. For a larger mirror the VM does no restore, and the checkout gets all objects from GitHub. The pack check of a large mirror ends after the checkout of most jobs (git_cache_restore_check). 0: no limit. Only git_cache_max_mib limits the size of the mirror that a job writes."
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
  description = "Expiry by last access, as on GitHub. The bucket deletes a cache entry when no job restored it for this number of days (lifecycle rule daysSinceCustomTime). A save and a restore hit set the GCS customTime of the entry. A hit patches the customTime of one entry at most once a day (one Class A operation). Build cache objects and git mirrors get customTime only at save. 0 turns it off, and then the age rule cache_retention_days applies. See https://jobvm.dev/docs/cache, \"Expiry by last access\"."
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
  description = "Fail a job at once with a clear reason when its labels cannot run. Examples are an unknown label, image or machine, or a size over a limit. The controller starts a small spot VM (e2-small, 10 min limit). The runner of this VM takes the job and fails it with the reason. False: such a job stays queued until GitHub cancels it (24 h)."
  type        = bool
  default     = true
}

variable "runson_labels" {
  description = "Take jobs with RunsOn labels (runs-on=ID/... and runs-on/...) as JobVM jobs. Default false: a test install next to a live RunsOn install does not take its jobs. jobvm migrate sets it to true when the workflows have RunsOn labels."
  type        = bool
  default     = false
}

variable "plain_labels" {
  description = "Plain runner labels that are JobVM jobs, mapped to JobVM label parts. Example: { dependabot = \"cpu=2/ram=8\" }. Use it for Dependabot updates on self-hosted runners (label dependabot). The CodeQL default setup needs a runner that GitHub sees before the job. For CodeQL, use a scale_set fleet with the name code-scanning. A key must not be jobvm, runs-on, self-hosted, an OS, an arch, an ubuntu-* name or a scale_set fleet name."
  type        = map(string)
  default     = {}
}

variable "wait_check_run" {
  description = "Tell on GitHub why a job waits. When jobs of a workflow run wait 3 minutes or more for JobVM, the commit gets one neutral check with the cause: the maximum number of VMs, a quota, no free machine, the max-parallel limit of the matrix, or a pause. A public repository gets only a neutral text without the cause. The check never fails the commit. It ends when no job of the run waits. A job that JobVM refuses because its repository is public also gets one neutral check for each commit, with the rules for an administrator. It needs the App permission Checks: read and write, and uses at most 600 GitHub calls in one hour."
  type        = bool
  default     = false
}

variable "repo_config" {
  description = "Read the repository config .github/jobvm.yml, else .github/runs-on.yml (RunsOn format), for a job that names a runner, image or pool that the install does not define. The GitHub App needs the permission Contents: read; without it, jobs use their labels only."
  type        = bool
  default     = true
}

variable "repo_config_scripts" {
  description = "Allow the preinstall and prerun scripts of a repository config. They run as root on the runner VM before the runner starts, also with isolation=strict. False: a job whose runner or image has a script fails with the reason. Each user who can push to the default branch can then run code as root with the VM service account: turn scripts on only when you trust all writers of the default branch of all repositories that the App can read."
  type        = bool
  default     = false
}

variable "repo_config_limits" {
  description = "Limits for the runners and images of a repository config. 0 or [] is no limit for that field. families are machine families (\"c3*\" for a prefix); a runner without family gets them. A fixed value over a limit fails the job; the upper end of a range is cut to the limit. Null: only the checks of job labels apply."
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
  description = "The controller removes a free runner that no job took after this time. A free runner is a runner whose own job started on another runner (a swap); it waits on the free list for another job of the same repository. In bursts of 100 serverless jobs on a test install, 4 to 5 such runners got no job and stayed online until their idle_limit. After the time, the controller removes the runner registration, and it deletes the VM of a VM runner. GitHub refuses the remove of a runner with a job; then the runner stays. Cost: one delayed task for each free runner, and up to 3 GitHub calls when the runner is still free. At most 9m: a free list entry ends after 10 min. \"0\": off; the runner then stops at idle_limit."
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
  description = "Preview: the wait before the launch of a new runner attempt (-a2 and later) that a runner swap or a swap check makes. After the wait, the launch reads the job status again, and a job that started on another runner gets no new runner. In bursts of 100 serverless jobs on a test install, 18 of 25 new runner attempts were more than the jobs needed (2 to 7 extra runners in each burst). Cost: a job whose runner is really lost waits this time longer. \"0\" (the default): off, the launch starts at once. At most 60s."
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
  description = "The Cloud Scheduler schedule (cron, UTC) of the lost VM check (POST /tasks/lostvm). A job VM can stop during its job. Then the check removes its runner registration at the next check run, not at the next janitor run (10 min). Cost: one Compute Engine list call for each run, and one or two GitHub calls for each stopped job VM. The check also runs a part of the scan that finds a queued job with a lost webhook (at most 720 GitHub calls in one hour, with the scan of the janitor). Empty: no check, and the janitor still does both."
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
  description = "Sticky disks: a push or workflow_dispatch job of another branch saves to the lineage of that branch, and a restore on another branch tries that branch lineage first and falls back to the default branch lineage (https://jobvm.dev/docs/sticky-disks). Each active branch lineage uses up to 2 warm images of the project quota IMAGES. false: only default branch jobs save, and all jobs restore the default branch lineage."
  type        = bool
  default     = false
}

variable "sticky_save_always" {
  description = "Sticky disks: allow the label sticky-save=always to save a sticky disk after a failed job when the save rule allows it and the VM was not preempted (https://jobvm.dev/docs/sticky-disks). Cancelled jobs, spot preemptions and max-hours timeouts still do not save. false: sticky-save=always is off, and sticky disks save only after a successful job."
  type        = bool
  default     = false
}

variable "sticky_max_repo_gb" {
  description = "Sticky disks: the stored image size limit per repository in GiB (https://jobvm.dev/docs/sticky-disks). After a save and in the janitor sweep, the controller deletes the oldest saved images of the repository until its stored images fit the limit; a new image larger than the limit is deleted at once. 0: no limit."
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
  description = "Egress of the runner user in strict isolation. \"open\": the job reaches each host (no metadata server). \"allowlist\": deny by default; an egress proxy on the VM allows only the GitHub hosts, the registry mirrors and strict_egress_allow. Standard jobs ignore it. See https://jobvm.dev/docs/security, \"Strict isolation\"."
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
  description = "True: the cache of a VM writes only to the ref of its job (the branch, the tag or refs/pull/N/merge). A runtime token of another job cannot write. pull_request_target runs, fork pull requests and scale set VMs only read. False: the runtime token decides the write scope (any GitHub token passes the check). See https://jobvm.dev/docs/security."
  type        = bool
  default     = true
}

variable "org_scope_cache" {
  description = "With organization runners (runner_scope = \"org\", or \"auto\" for an organization owner). true gives the VMs the cache of the repository of the webhook job. But GitHub can give the VM a job of another repository of the owner. That job then reads and writes the cache of the first repository. False: no cache in org scope."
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
  description = "How a warm pool finds its size when the pool sets no policy. static: size and schedule. predictive: the forecast of the job arrivals of the same hour of the week. The forecast is the P90 of the 3-minute burst in the next 30 minutes. It is 0 when no jobs come, and at most size or the schedule size. Until the pool has one week of history, predictive uses the static size. max_usd_month in a pool limits the idle cost in both policies."
  type        = string
  default     = "static"
  validation {
    condition     = contains(["static", "predictive"], var.pool_policy)
    error_message = "pool_policy must be static or predictive."
  }
}

variable "pool_default" {
  description = "The default hot pool of a small install. Off by default. enabled: true makes a warm pool in mode hot for the jobs of one plain label: labels (without jobvm/, for example cpu=4), or empty for the label that the most jobs used in the last 14 days (at the start: runs-on: jobvm). size: 1 or 2 running VMs from the start to the end of hours (whole hours, for example 8-18) on days (the cron day-of-week field, 1-5 is Monday to Friday) in timezone (IANA). 0 VMs at other times. spot: spot pool VMs (default true). max_usd_month limits the idle cost in the hours of the pool (0: no limit): the pool has at most max_usd_month / (hours a month x the price of one VM per hour) VMs, so a limit below the cost of one VM gives 0 VMs. Estimated cost: size x 217 hours a month (8-18 on 5 days) x the spot price; about 13 USD a month for one c4d-standard-2 with a 75 GB disk and an external IP in us-central1. Measured start: hot pool 13 s p50, 27 s p90; no pool 29 to 31 s p50."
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
  description = "Worker pools: hosts that run jobvm-worker and take jobs over outbound HTTPS calls. token_secret is the ID of a Secret Manager secret. The secret holds the SHA-256 hex hash of the pool token, not the token. The controller reads the hash from a file mount again after 30 s, so a new secret version revokes a token. allowed_repos lists the repositories (owner/repo or owner/*) whose jobs the pool may take. An empty list means all. Set allowed_repos for a pool with the process provider, because its jobs can read the pool token. labeled_only is not a security control. Times are in seconds."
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
  description = "The disk class of a job without the labels disk=, disk-type= and extras=local-ssd (https://jobvm.dev/docs/cost, Disk). standard or balanced: the family default (pd-balanced, or hyperdisk-balanced on a Hyperdisk-only family). ssd: pd-ssd. fast (the fast preset): local SSD when the machine type has one, else Hyperdisk Balanced with disk_fast_iops and disk_fast_mbps on a Hyperdisk-only family (c4, c4a, c4d, n4, n4a, n4d), else pd-ssd. A job with the label disk=balanced keeps the default disk."
  type        = string
  default     = "standard"
  validation {
    condition     = contains(["standard", "balanced", "ssd", "fast"], var.disk_default)
    error_message = "disk_default must be standard, balanced, ssd or fast."
  }
}

variable "disk_fast_iops" {
  description = "The provisioned IOPS of the Hyperdisk Balanced boot disk of disk=fast on a shape without a local SSD (https://jobvm.dev/docs/cost, Disk). 0 means 15000, the value that a disk test measured. The IOPS above 3000 cost about 0.005 USD per IOPS-month. More IOPS help only parallel I/O: at queue depth 1 the network latency is the limit."
  type        = number
  default     = 0
  validation {
    condition     = var.disk_fast_iops == 0 || (var.disk_fast_iops >= 3000 && var.disk_fast_iops <= 160000 && floor(var.disk_fast_iops) == var.disk_fast_iops)
    error_message = "disk_fast_iops must be 0 or a whole number from 3000 to 160000."
  }
}

variable "disk_fast_mbps" {
  description = "The provisioned throughput in MiB/s of the Hyperdisk Balanced boot disk of disk=fast on a shape without a local SSD (https://jobvm.dev/docs/cost, Disk). 0 means 400: in the disk tests, 500 MiB/s gave 400 MiB/s on 4 vCPU machines. The throughput above 140 MiB/s costs about 0.04 USD per MiB/s-month. It must be from IOPS / 256 to IOPS / 4."
  type        = number
  default     = 0
  validation {
    condition     = var.disk_fast_mbps == 0 || (var.disk_fast_mbps >= 140 && var.disk_fast_mbps <= 2400 && floor(var.disk_fast_mbps) == var.disk_fast_mbps)
    error_message = "disk_fast_mbps must be 0 or a whole number from 140 to 2400."
  }
}

variable "disk_default_iops" {
  description = "The provisioned IOPS of a Hyperdisk Balanced boot disk without the provisioned performance of disk=fast (https://jobvm.dev/docs/cost, Disk). 0 for this setting and for disk_default_mbps: Google selects both by the disk size (75 GB: 3450 IOPS and 252 MiB/s) and bills the part above 3000 IOPS and 140 MiB/s. For the part with no charge, set 3000 here and 140 in disk_default_mbps: the disk costs less, and a job that reads or writes much can take longer. 0 with a value in disk_default_mbps means 3000."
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
  description = "The boot disk size in GB of a job without the label disk=. 0 means the label default, 75 GB. A smaller disk fits more parallel jobs in the disk quota of the region (HDB_TOTAL_GB for the default c4d and n4a jobs, SSD_TOTAL_GB for pd-balanced). A new project has 500 GB: 6 jobs with 75 GB, or 12 with 40 GB. A job then has less space for Docker images and caches. The image alias min_disk_gb and the image size have priority. jobvm init --fit-quotas sets it. See https://jobvm.dev/docs/quotas, First run in a new project."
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
  description = "Turn on the Shielded VM vTPM and integrity monitoring on the runner VMs. Off by default: the vTPM added 2 to 3.5 s to each VM start, before the kernel starts (measured on n2d, c3d, t2a and c4a). A runner VM runs one job and is then deleted; turn it on when a policy needs measured boot."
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
  description = "Family fallback for jobs that name no machine (no type=, family=, gpu= or nested-virt): auto tries all default families, the cheapest per unit of work first (USD per hour divided by the family speed); off uses only the first default family that has the shape of the job. A job with type=, family= or gpu= never falls back."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "off"], var.machine_fallback)
    error_message = "machine_fallback must be auto or off."
  }
}

variable "default_families_x64" {
  description = "The default machine families for x64 jobs that name no machine. The controller sorts their machine types by the price per unit of work, so the order matters only when machine_fallback is off: then the controller uses only the first family that has the shape of the job. Empty means the controller default (c4d, c3d, n2d, n2, t2d, c3)."
  type        = list(string)
  default     = ["c4d", "c3d", "n2d", "n2", "t2d", "c3"]
}

variable "default_families_arm64" {
  description = "The default machine families for arm64 jobs that name no machine. The controller sorts their machine types by the price per unit of work, so the order matters only when machine_fallback is off: then the controller uses only the first family that has the shape of the job. Empty means the controller default (n4a, c4a, t2a)."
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
  description = "Re-run a failed job once when the controller removed the runner of the job while the job ran (the last second before the delete of an idle runner, https://jobvm.dev/docs/runner-lifecycle). Off by default: a false re-run repeats the side effects of the job, for example a deploy. Off, the controller still emits the event job.relaunch runner_deleted with the outcome off. The label retry=false and spot_max_attempts apply."
  type        = bool
  default     = false
}

variable "spot_preemption_notice" {
  description = "Give each spot VM a preemption notice of 120 s (Compute Engine scheduling.preemptionNoticeDuration). GCE then sets instance/preempted to TRUE 120 s before the shutdown signal. Thus the agent has the time to stop the job and save its facts, use and profile (https://jobvm.dev/docs/spot-notice). After a preemption, the VM runs (and costs) up to 120 s more. The agent does not power off the VM: GCE stops it at the end of the notice. false: the GCE default, about 30 s from the notice to the stop."
  type        = bool
  default     = true
}

variable "spot_early_notice" {
  description = "Write the event vm.preempt_notice (reason guest_notice) when the cleanup of a failed job reads the spot notice from the guest attribute jobvm/preempt. The event comes before the wait for the Google preemption record and before the VM delete, so the preemption reason is in the log early. The guest writes the notice, so the event is not proof: only the Google record re-runs the job (https://jobvm.dev/docs/spot-notice). Off by default."
  type        = bool
  default     = false
}

variable "insert_hedge_after" {
  description = "When a VM insert has no answer after this time, the controller starts a second insert with another disk type, zone or machine family of the job. The VM whose insert ends first runs the job; the controller deletes the other (https://jobvm.dev/docs/start-time, Hedge of a slow insert). \"0s\" turns it off."
  type        = string
  default     = "30s"
  validation {
    condition     = can(regex("^([0-9]+(ms|s|m))+$", var.insert_hedge_after))
    error_message = "insert_hedge_after must be a Go duration such as 30s, 1m or 0s."
  }
}

variable "regional_insert" {
  description = "The controller makes one regional insert for all allowed zones of a machine type and provisioning model (GCE regionInstances.bulkInsert, ANY_SINGLE_ZONE). GCE then selects a zone with capacity. When all zones have a stockout, the controller tries the next machine type, model or region, as before. A sticky disk VM and a job with zone= stay zonal (https://jobvm.dev/docs/start-time, Regional insert). Off by default: on a test install, the insert p50 was 14.9 s, against 7.97 s for zonal inserts (https://jobvm.dev/docs/start-time, Measured result of the regional insert)."
  type        = bool
  default     = false # measured slower than zonal; keep it off (https://jobvm.dev/docs/start-time)
}

variable "regional_hedge_after" {
  description = "With regional_insert = true: when the regional insert has no VM after this time, the controller starts the zonal inserts of the same zones with a second VM. The VM whose insert ends first runs the job; the controller deletes the other. When the zonal inserts find no capacity, the controller does not wait for the regional insert and tries the next option (https://jobvm.dev/docs/start-time, Regional insert). \"0s\" turns it off."
  type        = string
  default     = "30s"
  validation {
    condition     = can(regex("^([0-9]+(ms|s|m))+$", var.regional_hedge_after))
    error_message = "regional_hedge_after must be a Go duration such as 30s, 1m or 0s."
  }
}

variable "image_warmup" {
  description = "Warm the default runner images (image_x64, image_arm64), and the images of the aliases (images) that jobs used in the last 4 days, in each zone of the launch plan: the zones of region and of overflow_regions. The first pd-balanced VM insert of a new image version in a zone is slow (33 to 152 s); after it, an insert takes 5 to 10 s. The zone loses this state after 60 to 75 min without use. The controller makes one pd-balanced disk of the image size from the image in each zone and deletes it when it is ready. Hyperdisk-balanced gets no warm-up: a disk did not warm it reliably, and its cold insert is 14 to 37 s. It does this when a new image version appears (at the next janitor run) and each image_warmup_minutes. Cost: one disk of the image size for 5 to 220 s in each zone, below 0.001 USD each. The disk counts toward the disk quota (SSD_TOTAL_GB) of the region for this time; a quota error skips the zone. See https://jobvm.dev/docs/start-time, Image warm-up."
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
  description = "The time limit of a slow start (https://jobvm.dev/docs/start-time, Region failover of a slow start). The clock starts when the new VM of a queued job is RUNNING. At the limit, the job can still be queued, and the runner of the VM can be registered but not online. In this case, if the job may use another region, the controller starts a replacement VM in another region. A job may use another region when overflow_regions has a region and the job has no region= or zone=. The controller then avoids the slow zone for 30 min. \"0s\" (default) turns it off. The suggested value is \"75s\"."
  type        = string
  default     = "0s" # off by default; https://jobvm.dev/docs/start-time tells when to turn it on
  validation {
    condition     = can(regex("^([0-9]+(ms|s|m))+$", var.slow_start_failover))
    error_message = "slow_start_failover must be a Go duration such as 75s, 2m or 0s."
  }
}

variable "prestart" {
  description = "\"on\" starts VMs early for the later jobs of a workflow run (for example needs: dependents). The controller uses the history of the same workflow and ref. It needs 3 past runs with the same jobs and labels. The controller deletes a pre-start VM that has no job after prestart_idle_limit, and you pay for that time (https://jobvm.dev/docs/start-time, Pre-start of later jobs). \"off\" (default) turns it off."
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
  description = "Image aliases for the label key image=NAME. A value is an image or image family path, or an object { x64 = PATH, arm64 = PATH, min_disk_gb = N }. Example: { full = { x64 = \"projects/P/global/images/family/jobvm-runner-ubuntu-2404-full\", arm64 = \"projects/P/global/images/family/jobvm-runner-ubuntu-2404-full-arm64\" } }. The RunsOn ids ubuntu24-full-* select the alias full, ubuntu26-full-* select ubuntu26-full, ubuntu26-minimal-* select ubuntu26. The JobVM ids ubuntu24-slim-* select the alias slim, ubuntu26-slim-* select ubuntu26-slim. An arm64 id needs an arm64 key."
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
  description = "The number of Cloud Tasks queues of the launch and other controller tasks (the completion tasks have their own queues: tasks_completion_queue_shards). In a burst, Cloud Tasks sends about 1 task per second from one queue, and less after error answers (measured in a boot time test). The controller spreads the tasks over the queues with a hash of the task name. The module always makes 16 launch queues, and this value sets how many of them the controller uses. Thus a lower value deletes no queue: Cloud Tasks blocks the name of a deleted queue for up to 3 days. Queues cost nothing when idle. A task that waits stays in its queue and runs from there. For a waiting launch task, the controller also looks in the queue that it had with 4 queues, the default up to 1.3.0. For a different change, set the value when no job waits."
  type        = number
  default     = 16
  validation {
    condition     = var.tasks_queue_shards >= 1 && var.tasks_queue_shards <= 16 && floor(var.tasks_queue_shards) == var.tasks_queue_shards
    error_message = "tasks_queue_shards must be a whole number from 1 to 16."
  }
}

variable "tasks_completion_queue_shards" {
  description = "The number of Cloud Tasks queues of the completion tasks: cleanup, swap, sticky, rerun, cancelstop, freestop and prestart-expire. Launch tasks answer errors for a quota (HTTP 429 and 500), and Cloud Tasks then slows the queue; on their own queues, the completion tasks do not wait for that back-off (measured on a test install). The module always makes 16 completion queues, and this value sets how many of them the controller uses, so a lower value deletes no queue. A change moves completion task names to other queues, so change it when no job runs."
  type        = number
  default     = 2
  validation {
    condition     = var.tasks_completion_queue_shards >= 1 && var.tasks_completion_queue_shards <= 16 && floor(var.tasks_completion_queue_shards) == var.tasks_completion_queue_shards
    error_message = "tasks_completion_queue_shards must be a whole number from 1 to 16."
  }
}

variable "controller_min_instances" {
  description = "The instances of the controller service that Cloud Run keeps warm (min instances). 0 (the default): Cloud Run starts instances when requests come, and the cost is about 0 with no jobs. A new instance is slower in its first requests (a benchmark measured cache part requests of 1 to 4 s on new instances). For an install with bursts of jobs, 1 or 2 keep that cost out of the first minute of a burst. Google bills each warm instance while it is idle, at the idle rate of request-based billing: about 9.86 USD per month for 1 instance and 19.71 USD for 2 (1 vCPU, 512 MiB, us-central1 list price, before the free tier; https://jobvm.dev/docs/cost)."
  type        = number
  default     = 0
  validation {
    condition     = var.controller_min_instances >= 0 && var.controller_min_instances <= 10 && floor(var.controller_min_instances) == var.controller_min_instances
    error_message = "controller_min_instances must be a whole number from 0 to 10 (the max instances of the controller service)."
  }
}

variable "controller_extra_env" {
  description = "Extra environment variables of the controller, for the settings that have no Terraform variable (for example JOBVM_QUEUED_SCAN_REPOS or JOBVM_QUOTA_AWARE). A value set by hand on the Cloud Run service stays only until the next apply; a value in this map stays. The module sets them on the controller service and on the tasks service (tasks_service). A name that the module sets is refused: use its Terraform variable. A name that starts with JOBVM_LICENSE and a name for a secret (it ends in _SECRET, _TOKEN, _PASSWORD or _KEY, or has PRIVATE_KEY in it) are refused too: the values are plain text in the service and in the Terraform state. Default: {} (no extra variables)."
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
  description = "Give the controller service an HTTP startup probe on /healthz/startup. Cloud Run then sends requests to a new instance only after its warm-up: the access tokens, the TLS connections, the public keys of the VM and runtime tokens, and the runner VMs of the cache (https://jobvm.dev/docs/architecture, \"Startup probe\"). The probe waits up to 240 s, the same as the default TCP probe. Set false only for a controller_image that has no /healthz/startup (an image built before this route): its revision does not start with the probe."
  type        = bool
  default     = true
}
