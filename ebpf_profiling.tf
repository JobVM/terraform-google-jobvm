# --- Job profile of the eBPF plugin -------------------------------------------
#
# The eBPF plugin makes a profile of each Linux VM job (https://jobvm.dev/docs/ebpf, "Job
# profile"): on-CPU and off-CPU profiles (OpenTelemetry eBPF profiler),
# the exec trace, disk I/O and block latency, run-queue latency and CPU
# steal, containers, package installs, JUnit test counts, GPU use, the
# flow file (flows: one line for each TCP connection with the raw host
# name, only in the profiles bucket; the events get the registrable
# domain of the 10 largest destinations), the job-end inventory
# (inventory: the folder sizes, the actions, the packages and the pulled
# images in inventory.json.gz, only in the profiles bucket; the events get
# the counts, the sizes and the action refs), the build records (build:
# the records that the build tools write anyway; build_records.tf) and the
# cache content use (cache-use: for each actions/cache restore, the
# restored bytes and the share of its folders that the job read; the
# paths only in cache_use.json.gz of the profiles bucket, the events get
# labels with fixed folder names).
# All parts but udp and tls-sni are on by default. udp (UDP and QUIC
# bytes for each destination, cgroup_skb programs on the job cgroup) and
# tls-sni (the TLS server name of each outbound connection; host names
# are customer data, the same rules as the flow file) are off until a
# measurement on GCE (https://jobvm.dev/docs/ebpf "UDP and QUIC bytes", "TLS server
# names"). The label extras=udp or extras=tls-sni turns one on for one
# job; extras=profiling does not. pmu (CPU cycles, instructions and IPC
# of each step) is off too: on C4 and C4A machines the launch then
# sets advancedMachineFeatures.performanceMonitoringUnit = ARCHITECTURAL;
# other families skip the part with a reason (https://jobvm.dev/docs/ebpf "CPU
# counters"). cache-use was opt-in from 2026-11-27 to
# 2026-11-28. Its new restore record costs +1.0 % (x64) and +0.9 %
# (arm64) of the restore time on 2-vCPU VMs (GCE, 2026-11-28; https://jobvm.dev/docs/ebpf
# "Cache content use", "Cost"). The label extras=no-cache-use turns it off
# for one job. The label extras=no-<part> turns one part off for one job
# (for example extras=no-cpu-profile), and extras=no-profiling turns all
# parts off. ebpf_profiling sets the
# default of each part. The parts need the plugin (ebpf_default or
# extras=ebpf).
#
# The per-job files (pprof profiles, the exec trace, the step time ranges,
# the test results) go to the profiles bucket of this install. The runner
# service account has no role on the bucket (a fix of a security review:
# job code must not write the files of another job). At the launch, the controller puts a signed POST policy into the
# metadata of each VM (jobvm-ebpf-upload-policy). The policy lets the VM
# create objects only in its own folder jobs/DATE/VM/, each of at most 64
# MiB, for 26 hours. The objects are created with the permissions of the
# controller service account (create only, under jobs/). A job cannot
# read, list, change or delete a file, and it cannot create the files of
# another VM. ebpf_profiles_legacy_upload gives the runner service
# account the old create role for job images with an older plugin.
#
# Data and privacy: the bucket and the job.timeline lines stay in this
# project. Function names, file names and test names never go to the
# vendor telemetry (https://jobvm.dev/docs/telemetry).

variable "ebpf_profiling" {
  description = "The default of each part of the job profile of the eBPF plugin (https://jobvm.dev/docs/ebpf, \"Job profile\"). All parts are on, except udp, tls-sni and pmu. The label extras=no-<part> turns a part off for one job. The parts are cpu-profile, offcpu, exec-trace, disk-io, sched, containers, packages, tests, gpu, flows, inventory, build, cache-use, udp (UDP and QUIC bytes for each destination), tls-sni (the TLS server name of each outbound connection, only in the flow file of the profiles bucket) and pmu (CPU cycles and instructions of each step on C4 and C4A machines; the launch asks for the guest PMU there). The label extras=no-profiling turns all parts off. The label extras=<part> turns a part on when it is false here; extras=profiling turns on all parts except udp, tls-sni and pmu."
  type = object({
    cpu_profile = optional(bool, true)
    offcpu      = optional(bool, true)
    exec_trace  = optional(bool, true)
    disk_io     = optional(bool, true)
    sched       = optional(bool, true)
    containers  = optional(bool, true)
    packages    = optional(bool, true)
    tests       = optional(bool, true)
    gpu         = optional(bool, true)
    flows       = optional(bool, true)
    inventory   = optional(bool, true)
    build       = optional(bool, true)
    cache_use   = optional(bool, true)
    udp         = optional(bool, false)
    tls_sni     = optional(bool, false)
    pmu         = optional(bool, false)
  })
  default  = {}
  nullable = false
}

variable "ebpf_profiles_bucket" {
  description = "Make the bucket <name>-profiles-<project>-<hex> for the per-job profile files (pprof, exec trace, step times, test results; https://jobvm.dev/docs/ebpf \"Job profile\"). Each VM can only create objects in its own folder jobs/DATE/VM/, with a signed upload policy. The runner service account has no role on the bucket (see ebpf_profiles_legacy_upload). false: no bucket; the files stay on the VM and go away with it."
  type        = bool
  default     = true
}

variable "ebpf_profiles_legacy_upload" {
  description = "When true, Terraform gives roles/storage.objectCreator on the full profiles bucket to the runner service account and the repo_service_accounts. Use it only for job images with an eBPF plugin built before 2026-11-27. These plugins have no upload policy, so without the role their per-job files do not go up. With the role, a job can create the files of another VM first. The default is false. This flag is deprecated: rebuild such images with a new JobVM image build."
  type        = bool
  default     = false
}

variable "ebpf_profiles_days" {
  description = "The days that the profiles bucket keeps a per-job file (ebpf_profiles_bucket)."
  type        = number
  default     = 30
  validation {
    condition     = var.ebpf_profiles_days >= 1 && var.ebpf_profiles_days <= 3650 && floor(var.ebpf_profiles_days) == var.ebpf_profiles_days
    error_message = "ebpf_profiles_days must be a whole number from 1 to 3650."
  }
}

variable "ebpf_file_limits_kib" {
  description = "The size limits of the per-job files, in KiB (https://jobvm.dev/docs/ebpf, \"Size limits of the per-job files\"). For net (net.jsonl.gz), inventory (inventory.json.gz) and build (build.jsonl.gz), the limit is the compressed size. For profile (profile.json) and steps (steps.json), the limit is the JSON size. At the limit, the plugin stops adding lines and writes a marker (\"cut\": true and the dropped count). Then job.timeline gets <file>_cut: true. The defaults have a wide margin over the largest files of 40 real jobs (https://jobvm.dev/docs/ebpf)."
  type = object({
    net       = optional(number, 512)
    inventory = optional(number, 256)
    build     = optional(number, 1024)
    profile   = optional(number, 256)
    steps     = optional(number, 64)
  })
  default  = {}
  nullable = false
  validation {
    condition     = alltrue([for k, v in var.ebpf_file_limits_kib : v >= 1 && v <= 65536 && floor(v) == v])
    error_message = "Each ebpf_file_limits_kib value must be a whole number from 1 to 65536 (KiB)."
  }
}

variable "ebpf_security_events" {
  description = "The destinations of the security notable events of the eBPF plugin (https://jobvm.dev/docs/ebpf, \"Security notable events\"): \"logging\" (the controller writes the event job.security to Cloud Logging, with the kind, the process, the step and the file path of each event), \"bucket\" (the hook uploads summary.json of each job to the folder of the job in the profiles bucket; needs ebpf_profiles_bucket). The default is both. [] turns both off: the events then stay only on the VM and go away with it."
  type        = list(string)
  default     = ["logging", "bucket"]
  nullable    = false
  validation {
    condition     = alltrue([for d in var.ebpf_security_events : contains(["logging", "bucket"], d)]) && length(distinct(var.ebpf_security_events)) == length(var.ebpf_security_events)
    error_message = "ebpf_security_events is a list of \"logging\" and \"bucket\", each at most once; [] turns them off."
  }
}

variable "ebpf_profile_export" {
  description = "Opt-in: also send the CPU and off-CPU profiles of each job to a profile backend of yours (https://jobvm.dev/docs/ebpf, \"Profile export\"). protocol: \"otlp\" (OTLP/HTTP profiles, POST ENDPOINT/v1development/profiles; the plugin forwards the samples of the job processes) or \"pyroscope\" (the Pyroscope ingest API, POST ENDPOINT/ingest with cpu.pb.gz and offcpu.pb.gz at the job end; also Grafana Cloud Profiles). endpoint: the http or https base URL, without a query and a user. auth_secret: the ID of a Secret Manager secret in the project with the headers in the OTEL_EXPORTER_OTLP_HEADERS format (for example Authorization=Basic%20...); Terraform passes the name, never the value. Function names and file names are customer data: they leave the project. null (the default): no export; the pprof files stay in the profiles bucket only."
  type = object({
    protocol    = string
    endpoint    = string
    auth_secret = optional(string, "")
  })
  default = null
  validation {
    condition     = var.ebpf_profile_export == null || contains(["otlp", "pyroscope"], try(var.ebpf_profile_export.protocol, ""))
    error_message = "ebpf_profile_export.protocol must be otlp or pyroscope."
  }
  validation {
    condition     = var.ebpf_profile_export == null || can(regex("^https?://[^/?#@\\s]+(/[^?#\\s]*)?$", try(var.ebpf_profile_export.endpoint, "")))
    error_message = "ebpf_profile_export.endpoint must be an http or https URL without a query, a fragment and a user. Put a token in auth_secret, not in the URL."
  }
  validation {
    condition     = var.ebpf_profile_export == null || can(regex("^([A-Za-z0-9_-]{1,255})?$", try(var.ebpf_profile_export.auth_secret, "")))
    error_message = "ebpf_profile_export.auth_secret must be a Secret Manager secret ID (letters, digits, _ and -), not a value."
  }
}

locals {
  # The opt-in profile export (variable ebpf_profile_export). The
  # controller copies these values to the VM metadata; the plugin reads
  # the secret at its start with the runner identity.
  ebpf_profile_export_secret = try(var.ebpf_profile_export.auth_secret, "")
  ebpf_profile_export_env = var.ebpf_profile_export == null ? {} : merge(
    {
      JOBVM_EBPF_PROFILE_EXPORT   = var.ebpf_profile_export.protocol
      JOBVM_EBPF_PROFILE_ENDPOINT = var.ebpf_profile_export.endpoint
    },
    local.ebpf_profile_export_secret != "" ? {
      JOBVM_EBPF_PROFILE_SECRET = "projects/${var.project_id}/secrets/${local.ebpf_profile_export_secret}/versions/latest"
    } : {},
  )
}

# The plugin reads the headers of the export at its start with the runner
# identity. In standard isolation job code has this identity too and can
# read the secret. Use isolation = "strict" when this is a problem (as for
# vm_otlp_headers_secret, otelcol.tf).
resource "google_secret_manager_secret_iam_member" "runner_profile_export" {
  count     = local.ebpf_profile_export_secret != "" ? 1 : 0
  project   = var.project_id
  secret_id = local.ebpf_profile_export_secret
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.runner.email}"
}

resource "google_secret_manager_secret_iam_member" "repo_sa_profile_export" {
  for_each  = local.ebpf_profile_export_secret != "" ? local.repo_sa_grant : toset([])
  project   = var.project_id
  secret_id = local.ebpf_profile_export_secret
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${each.value}"
}

locals {
  # The parts that are on by default, in the names of the labels.
  ebpf_profiling_parts = [for k, v in var.ebpf_profiling : replace(k, "_", "-") if v]
  ebpf_profiles_on     = var.ebpf_profiles_bucket
  ebpf_security_dests  = sort([for d in var.ebpf_security_events : d if d != "bucket" || var.ebpf_profiles_bucket])
  ebpf_security_env    = length(local.ebpf_security_dests) > 0 ? join(",", local.ebpf_security_dests) : "off"
  # The controller env of this part (vendor_telemetry.tf).
  ebpf_profiling_env = merge(
    local.ebpf_profile_export_env,
    {
      JOBVM_EBPF_PROFILING   = length(local.ebpf_profiling_parts) > 0 ? join(",", sort(local.ebpf_profiling_parts)) : "none"
      JOBVM_EBPF_FILE_LIMITS = join(",", [for k in sort(keys(var.ebpf_file_limits_kib)) : "${k}=${var.ebpf_file_limits_kib[k]}"])
      # The destinations of the security notable events. "bucket" needs
      # the profiles bucket: without it, only "logging" stays.
      JOBVM_EBPF_SECURITY = local.ebpf_security_env
    },
    local.ebpf_profiles_on ? {
      JOBVM_EBPF_UPLOAD_URL = "gs://${google_storage_bucket.profiles[0].name}/jobs"
      # The signed upload policy of each VM (controller_profiles_create,
      # controller_signs_as_self in main.tf).
      JOBVM_EBPF_UPLOAD_SIGNER = google_service_account.controller.email
      JOBVM_EBPF_LEGACY_UPLOAD = tostring(var.ebpf_profiles_legacy_upload)
      # The job end reads profile.json of a cut guest report
      # (controller_profiles_report below).
      JOBVM_EBPF_PROFILE_READ = "true"
    } : {},
  )
}

resource "google_storage_bucket" "profiles" {
  count                       = local.ebpf_profiles_on ? 1 : 0
  project                     = var.project_id
  name                        = "${var.name}-profiles-${var.project_id}-${random_id.bucket.hex}"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true
  # CMEK (cmek.tf): the default key of new objects.
  dynamic "encryption" {
    for_each = local.kms_key != "" ? [1] : []
    content {
      default_kms_key_name = local.kms_key
    }
  }
  lifecycle_rule {
    condition {
      age = var.ebpf_profiles_days
      # With runtime_attestation, the attestations/ keep their own days.
      matches_prefix = var.runtime_attestation ? ["jobs/"] : null
    }
    action {
      type = "Delete"
    }
  }
  dynamic "lifecycle_rule" {
    for_each = var.runtime_attestation ? [1] : []
    content {
      condition {
        age            = var.runtime_attestation_days
        matches_prefix = ["attestations/"]
      }
      action {
        type = "Delete"
      }
    }
  }
  depends_on = [google_project_service.apis, google_kms_crypto_key_iam_member.agents]
}

# The signer of the upload policies: a signed upload acts with the
# permissions of the controller service account. Create only, under jobs/:
# no read, no list, no overwrite, no delete.
# Rule: give this account no delete right on this bucket, and no role that has
# it (for example objectUser or objectAdmin). With storage.objects.delete, GCS
# lets a signed upload replace a file, so a job could change its files later.
resource "google_storage_bucket_iam_member" "controller_profiles_create" {
  count  = local.ebpf_profiles_on ? 1 : 0
  bucket = google_storage_bucket.profiles[0].name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title       = "jobvm-profile-folders"
    description = "Only the per-job folders jobs/DATE/VM/."
    expression  = "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.profiles[0].name}/objects/jobs/\")"
  }
}

# Legacy only (ebpf_profiles_legacy_upload): the old images upload with
# the VM identity. Create only: no read, no list, no overwrite, no delete.
resource "google_storage_bucket_iam_member" "runner_profiles" {
  count  = local.ebpf_profiles_on && var.ebpf_profiles_legacy_upload ? 1 : 0
  bucket = google_storage_bucket.profiles[0].name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.runner.email}"
}

# The controller reads only the full report profile.json of each job (a
# cut guest attribute; https://jobvm.dev/docs/ebpf "Full report at the controller"). No
# list, and no other file: the flow file and the inventory stay unread
# unless osv_scan or insights_tests gives the full read (osv_scan.tf), or
# runtime_attestation adds the files of the statement
# (runtime_attestation.tf).
resource "google_storage_bucket_iam_member" "controller_profiles_report" {
  count  = local.ebpf_profiles_on ? 1 : 0
  bucket = google_storage_bucket.profiles[0].name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.controller.email}"
  # profile.json: the full report at the job end. cpu.pb.gz and
  # offcpu.pb.gz: the flame graph page of the console (https://jobvm.dev/docs/ebpf,
  # "Flame graph in the console"). No list, and no other file (the flow
  # file, the inventory, the tests), except the files of the runtime
  # attestation when runtime_attestation is on.
  condition {
    title       = "jobvm-profile-files"
    description = local.attest_on ? "Only profile.json, cpu.pb.gz and offcpu.pb.gz of the jobs and the files of the runtime attestation." : "Only profile.json, cpu.pb.gz and offcpu.pb.gz of the jobs."
    expression = join("", [
      "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.profiles[0].name}/objects/jobs/\") && (",
      join(" || ", [for f in concat(["profile.json", "cpu.pb.gz", "offcpu.pb.gz"], local.attest_on ? local.attest_files : []) : "resource.name.endsWith(\"/${f}\")"]),
      ")",
    ])
  }
}

output "ebpf_profiles_bucket" {
  description = "The bucket of the per-job profile files (ebpf_profiles_bucket); null when off. Read it with your own identity: gsutil ls gs://BUCKET/jobs/."
  value       = local.ebpf_profiles_on ? google_storage_bucket.profiles[0].name : null
}
