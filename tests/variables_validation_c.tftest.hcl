# The validation of the variables in variables.tf (part 3: egress, presets, pools, hedges, pre-start and limits). Each variable has
# accept runs with a valid value and reject runs with an invalid value.
# A reject run must fail on the variable. An offline plan with mock
# providers: `tofu test` or `terraform test` in terraform/.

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
  project_id     = "jobvm-fake-project"
  allowed_owners = ["octo-org"]
  # A module release has a digest (scripts/module-release.sh).
  controller_image_digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"
}

run "private_egress_accept_1" {
  command = plan
  variables {
    private_egress = "self_nat"
  }
}

run "private_egress_accept_2" {
  command = plan
  variables {
    private_egress = null
  }
}

run "private_egress_reject_1" {
  command = plan
  variables {
    private_egress = "nat"
  }
  expect_failures = [var.private_egress]
}


run "cache_archive_ram_min_mib_accept_1" {
  command = plan
  variables {
    cache_archive_ram_min_mib = 0
  }
}

run "cache_archive_ram_min_mib_accept_2" {
  command = plan
  variables {
    cache_archive_ram_min_mib = 8192
  }
}

run "cache_archive_ram_min_mib_accept_3" {
  command = plan
  variables {
    cache_archive_ram_min_mib = 4194304
  }
}

run "cache_archive_ram_min_mib_reject_1" {
  command = plan
  variables {
    cache_archive_ram_min_mib = -1
  }
  expect_failures = [var.cache_archive_ram_min_mib]
}

run "cache_archive_ram_min_mib_reject_2" {
  command = plan
  variables {
    cache_archive_ram_min_mib = 4194305
  }
  expect_failures = [var.cache_archive_ram_min_mib]
}

run "cache_archive_ram_min_mib_reject_3" {
  command = plan
  variables {
    cache_archive_ram_min_mib = 1.5
  }
  expect_failures = [var.cache_archive_ram_min_mib]
}

run "disk_default_gb_accept_1" {
  command = plan
  variables {
    disk_default_gb = 0
  }
}

run "disk_default_gb_accept_2" {
  command = plan
  variables {
    disk_default_gb = 10
  }
}

run "disk_default_gb_accept_3" {
  command = plan
  variables {
    disk_default_gb = 65536
  }
}

run "disk_default_gb_reject_1" {
  command = plan
  variables {
    disk_default_gb = 5
  }
  expect_failures = [var.disk_default_gb]
}

run "disk_default_gb_reject_2" {
  command = plan
  variables {
    disk_default_gb = 65537
  }
  expect_failures = [var.disk_default_gb]
}

run "disk_default_gb_reject_3" {
  command = plan
  variables {
    disk_default_gb = 75.5
  }
  expect_failures = [var.disk_default_gb]
}

run "vm_zram_accept_1" {
  command = plan
  variables {
    vm_zram = "auto"
  }
}

run "vm_zram_accept_2" {
  command = plan
  variables {
    vm_zram = "on"
  }
}

run "vm_zram_accept_3" {
  command = plan
  variables {
    vm_zram = "off"
  }
}

run "vm_zram_accept_4" {
  command = plan
  variables {
    vm_zram = "50"
  }
}

run "vm_zram_accept_5" {
  command = plan
  variables {
    vm_zram = "100"
  }
}

run "vm_zram_reject_1" {
  command = plan
  variables {
    vm_zram = "0"
  }
  expect_failures = [var.vm_zram]
}

run "vm_zram_reject_2" {
  command = plan
  variables {
    vm_zram = "101"
  }
  expect_failures = [var.vm_zram]
}

run "vm_zram_reject_3" {
  command = plan
  variables {
    vm_zram = "half"
  }
  expect_failures = [var.vm_zram]
}

run "machine_fallback_accept_1" {
  command = plan
  variables {
    machine_fallback = "auto"
  }
}

run "machine_fallback_accept_2" {
  command = plan
  variables {
    machine_fallback = "off"
  }
}

run "machine_fallback_reject_1" {
  command = plan
  variables {
    machine_fallback = "on"
  }
  expect_failures = [var.machine_fallback]
}

run "spot_flip_threshold_accept_1" {
  command = plan
  variables {
    spot_flip_threshold = 0
  }
}

run "spot_flip_threshold_accept_2" {
  command = plan
  variables {
    spot_flip_threshold = 3
  }
}

run "spot_flip_threshold_reject_1" {
  command = plan
  variables {
    spot_flip_threshold = -1
  }
  expect_failures = [var.spot_flip_threshold]
}

run "spot_flip_threshold_reject_2" {
  command = plan
  variables {
    spot_flip_threshold = 1.5
  }
  expect_failures = [var.spot_flip_threshold]
}

run "spot_max_attempts_accept_1" {
  command = plan
  variables {
    spot_max_attempts = 1
  }
}

run "spot_max_attempts_accept_2" {
  command = plan
  variables {
    spot_max_attempts = 3
  }
}

run "spot_max_attempts_reject_1" {
  command = plan
  variables {
    spot_max_attempts = 0
  }
  expect_failures = [var.spot_max_attempts]
}

run "spot_max_attempts_reject_2" {
  command = plan
  variables {
    spot_max_attempts = 2.5
  }
  expect_failures = [var.spot_max_attempts]
}

run "insert_hedge_after_accept_1" {
  command = plan
  variables {
    insert_hedge_after = "0s"
  }
}

run "insert_hedge_after_accept_2" {
  command = plan
  variables {
    insert_hedge_after = "30s"
  }
}

run "insert_hedge_after_accept_3" {
  command = plan
  variables {
    insert_hedge_after = "1m30s"
  }
}

run "insert_hedge_after_reject_1" {
  command = plan
  variables {
    insert_hedge_after = "30"
  }
  expect_failures = [var.insert_hedge_after]
}

run "insert_hedge_after_reject_2" {
  command = plan
  variables {
    insert_hedge_after = "1h"
  }
  expect_failures = [var.insert_hedge_after]
}

run "insert_hedge_after_reject_3" {
  command = plan
  variables {
    insert_hedge_after = "-5s"
  }
  expect_failures = [var.insert_hedge_after]
}

run "regional_hedge_after_accept_1" {
  command = plan
  variables {
    regional_hedge_after = "0s"
  }
}

run "regional_hedge_after_accept_2" {
  command = plan
  variables {
    regional_hedge_after = "30s"
  }
}

run "regional_hedge_after_accept_3" {
  command = plan
  variables {
    regional_hedge_after = "1m"
  }
}

run "regional_hedge_after_reject_1" {
  command = plan
  variables {
    regional_hedge_after = "30"
  }
  expect_failures = [var.regional_hedge_after]
}

run "regional_hedge_after_reject_2" {
  command = plan
  variables {
    regional_hedge_after = "1h"
  }
  expect_failures = [var.regional_hedge_after]
}

run "regional_hedge_after_reject_3" {
  command = plan
  variables {
    regional_hedge_after = "fast"
  }
  expect_failures = [var.regional_hedge_after]
}

run "image_warmup_minutes_accept_1" {
  command = plan
  variables {
    image_warmup_minutes = 10
  }
}

run "image_warmup_minutes_accept_2" {
  command = plan
  variables {
    image_warmup_minutes = 30
  }
}

run "image_warmup_minutes_accept_3" {
  command = plan
  variables {
    image_warmup_minutes = 120
  }
}

run "image_warmup_minutes_reject_1" {
  command = plan
  variables {
    image_warmup_minutes = 9
  }
  expect_failures = [var.image_warmup_minutes]
}

run "image_warmup_minutes_reject_2" {
  command = plan
  variables {
    image_warmup_minutes = 121
  }
  expect_failures = [var.image_warmup_minutes]
}

run "image_warmup_minutes_reject_3" {
  command = plan
  variables {
    image_warmup_minutes = 30.5
  }
  expect_failures = [var.image_warmup_minutes]
}

run "slow_start_failover_accept_1" {
  command = plan
  variables {
    slow_start_failover = "0s"
  }
}

run "slow_start_failover_accept_2" {
  command = plan
  variables {
    slow_start_failover = "75s"
  }
}

run "slow_start_failover_accept_3" {
  command = plan
  variables {
    slow_start_failover = "2m"
  }
}

run "slow_start_failover_reject_1" {
  command = plan
  variables {
    slow_start_failover = "75"
  }
  expect_failures = [var.slow_start_failover]
}

run "slow_start_failover_reject_2" {
  command = plan
  variables {
    slow_start_failover = "1h"
  }
  expect_failures = [var.slow_start_failover]
}

run "slow_start_failover_reject_3" {
  command = plan
  variables {
    slow_start_failover = "soon"
  }
  expect_failures = [var.slow_start_failover]
}

run "prestart_accept_1" {
  command = plan
  variables {
    prestart = "off"
  }
}

run "prestart_accept_2" {
  command = plan
  variables {
    prestart = "on"
  }
}

run "prestart_reject_1" {
  command = plan
  variables {
    prestart = "auto"
  }
  expect_failures = [var.prestart]
}

run "prestart_idle_limit_accept_1" {
  command = plan
  variables {
    prestart_idle_limit = "3m"
  }
}

run "prestart_idle_limit_accept_2" {
  command = plan
  variables {
    prestart_idle_limit = "90s"
  }
}

run "prestart_idle_limit_reject_1" {
  command = plan
  variables {
    prestart_idle_limit = "0s"
  }
  expect_failures = [var.prestart_idle_limit]
}

run "prestart_idle_limit_reject_2" {
  command = plan
  variables {
    prestart_idle_limit = "3"
  }
  expect_failures = [var.prestart_idle_limit]
}

run "prestart_idle_limit_reject_3" {
  command = plan
  variables {
    prestart_idle_limit = "3h"
  }
  expect_failures = [var.prestart_idle_limit]
}

run "prestart_max_per_run_accept_1" {
  command = plan
  variables {
    prestart_max_per_run = 1
  }
}

run "prestart_max_per_run_accept_2" {
  command = plan
  variables {
    prestart_max_per_run = 4
  }
}

run "prestart_max_per_run_reject_1" {
  command = plan
  variables {
    prestart_max_per_run = 0
  }
  expect_failures = [var.prestart_max_per_run]
}

run "prestart_max_per_run_reject_2" {
  command = plan
  variables {
    prestart_max_per_run = 1.5
  }
  expect_failures = [var.prestart_max_per_run]
}

run "prestart_max_vms_accept_1" {
  command = plan
  variables {
    prestart_max_vms = 1
  }
}

run "prestart_max_vms_accept_2" {
  command = plan
  variables {
    prestart_max_vms = 10
  }
}

run "prestart_max_vms_reject_1" {
  command = plan
  variables {
    prestart_max_vms = 0
  }
  expect_failures = [var.prestart_max_vms]
}

run "prestart_max_vms_reject_2" {
  command = plan
  variables {
    prestart_max_vms = 2.5
  }
  expect_failures = [var.prestart_max_vms]
}

run "billing_export_dataset_accept_1" {
  command = plan
  variables {
    billing_export_dataset = ""
  }
}

run "billing_export_dataset_accept_2" {
  command = plan
  variables {
    billing_export_dataset = "jobvm_billing"
  }
}

run "billing_export_dataset_reject_1" {
  command = plan
  variables {
    billing_export_dataset = "jobvm-billing"
  }
  expect_failures = [var.billing_export_dataset]
}

run "billing_export_dataset_reject_2" {
  command = plan
  variables {
    billing_export_dataset = "jobvm.billing"
  }
  expect_failures = [var.billing_export_dataset]
}

run "spend_limit_daily_usd_accept_1" {
  command = plan
  variables {
    spend_limit_daily_usd = 0
  }
}

run "spend_limit_daily_usd_accept_2" {
  command = plan
  variables {
    spend_limit_daily_usd = 50.5
  }
}

run "spend_limit_daily_usd_reject_1" {
  command = plan
  variables {
    spend_limit_daily_usd = -1
  }
  expect_failures = [var.spend_limit_daily_usd]
}

run "spend_limit_monthly_usd_accept_1" {
  command = plan
  variables {
    spend_limit_monthly_usd = 0
  }
}

run "spend_limit_monthly_usd_accept_2" {
  command = plan
  variables {
    spend_limit_monthly_usd = 1000
  }
}

run "spend_limit_monthly_usd_reject_1" {
  command = plan
  variables {
    spend_limit_monthly_usd = -1
  }
  expect_failures = [var.spend_limit_monthly_usd]
}

run "spend_limit_owners_accept_1" {
  command = plan
  variables {
    spend_limit_owners = { "octo-org" = 100 }
  }
}

run "spend_limit_owners_reject_1" {
  command = plan
  variables {
    spend_limit_owners = { "octo-org" = 0 }
  }
  expect_failures = [var.spend_limit_owners]
}

run "spend_soft_percent_accept_1" {
  command = plan
  variables {
    spend_soft_percent = 1
  }
}

run "spend_soft_percent_accept_2" {
  command = plan
  variables {
    spend_soft_percent = 80
  }
}

run "spend_soft_percent_accept_3" {
  command = plan
  variables {
    spend_soft_percent = 99
  }
}

run "spend_soft_percent_reject_1" {
  command = plan
  variables {
    spend_soft_percent = 0
  }
  expect_failures = [var.spend_soft_percent]
}

run "spend_soft_percent_reject_2" {
  command = plan
  variables {
    spend_soft_percent = 100
  }
  expect_failures = [var.spend_soft_percent]
}

run "max_vms_accept_1" {
  command = plan
  variables {
    max_vms = 0
  }
}

run "max_vms_accept_2" {
  command = plan
  variables {
    max_vms = 10
  }
}

run "max_vms_reject_1" {
  command = plan
  variables {
    max_vms = -1
  }
  expect_failures = [var.max_vms]
}

run "max_vcpus_accept_1" {
  command = plan
  variables {
    max_vcpus = 0
  }
}

run "max_vcpus_accept_2" {
  command = plan
  variables {
    max_vcpus = 64
  }
}

run "max_vcpus_reject_1" {
  command = plan
  variables {
    max_vcpus = -1
  }
  expect_failures = [var.max_vcpus]
}

run "budget_amount_accept_1" {
  command = plan
  variables {
    budget_amount = 0
  }
}

run "budget_amount_accept_2" {
  command = plan
  variables {
    budget_amount          = 500
    budget_billing_account = "000000-000000-000000"
  }
}

run "budget_amount_reject_1" {
  command = plan
  variables {
    budget_amount = -1
  }
  expect_failures = [var.budget_amount]
}

run "budget_stop_percent_accept_1" {
  command = plan
  variables {
    budget_stop_percent = 100
  }
}

run "budget_stop_percent_accept_2" {
  command = plan
  variables {
    budget_stop_percent = 150
  }
}

run "budget_stop_percent_reject_1" {
  command = plan
  variables {
    budget_stop_percent = 0
  }
  expect_failures = [var.budget_stop_percent]
}

run "budget_stop_percent_reject_2" {
  command = plan
  variables {
    budget_stop_percent = -10
  }
  expect_failures = [var.budget_stop_percent]
}

run "job_limit_monthly_accept_1" {
  command = plan
  variables {
    job_limit_monthly = 0
  }
}

run "job_limit_monthly_accept_2" {
  command = plan
  variables {
    job_limit_monthly = 1000
  }
}

run "job_limit_monthly_reject_1" {
  command = plan
  variables {
    job_limit_monthly = -1
  }
  expect_failures = [var.job_limit_monthly]
}

run "job_limit_monthly_reject_2" {
  command = plan
  variables {
    job_limit_monthly = 1.5
  }
  expect_failures = [var.job_limit_monthly]
}

run "debug_max_minutes_accept_1" {
  command = plan
  variables {
    debug_max_minutes = 1
  }
}

run "debug_max_minutes_accept_2" {
  command = plan
  variables {
    debug_max_minutes = 60
  }
}

run "debug_max_minutes_reject_1" {
  command = plan
  variables {
    debug_max_minutes = 0
  }
  expect_failures = [var.debug_max_minutes]
}

run "debug_max_minutes_reject_2" {
  command = plan
  variables {
    debug_max_minutes = 61
  }
  expect_failures = [var.debug_max_minutes]
}

run "debug_max_minutes_reject_3" {
  command = plan
  variables {
    debug_max_minutes = 5.5
  }
  expect_failures = [var.debug_max_minutes]
}

run "obi_trace_ratio_accept_1" {
  command = plan
  variables {
    obi_trace_ratio = 0
  }
}

run "obi_trace_ratio_accept_2" {
  command = plan
  variables {
    obi_trace_ratio = 0.5
  }
}

run "obi_trace_ratio_accept_3" {
  command = plan
  variables {
    obi_trace_ratio = 1
  }
}

run "obi_trace_ratio_reject_1" {
  command = plan
  variables {
    obi_trace_ratio = -0.1
  }
  expect_failures = [var.obi_trace_ratio]
}

run "obi_trace_ratio_reject_2" {
  command = plan
  variables {
    obi_trace_ratio = 1.1
  }
  expect_failures = [var.obi_trace_ratio]
}

run "proxy_trace_percent_accept_1" {
  command = plan
  variables {
    proxy_trace_percent = 0
  }
}

run "proxy_trace_percent_accept_2" {
  command = plan
  variables {
    proxy_trace_percent = 100
  }
}

run "proxy_trace_percent_reject_1" {
  command = plan
  variables {
    proxy_trace_percent = -1
  }
  expect_failures = [var.proxy_trace_percent]
}

run "proxy_trace_percent_reject_2" {
  command = plan
  variables {
    proxy_trace_percent = 101
  }
  expect_failures = [var.proxy_trace_percent]
}

run "proxy_access_log_percent_accept_1" {
  command = plan
  variables {
    proxy_access_log_percent = 1
  }
}

run "proxy_access_log_percent_accept_2" {
  command = plan
  variables {
    proxy_access_log_percent = 100
  }
}

run "proxy_access_log_percent_reject_1" {
  command = plan
  variables {
    proxy_access_log_percent = 0
  }
  expect_failures = [var.proxy_access_log_percent]
}

run "proxy_access_log_percent_reject_2" {
  command = plan
  variables {
    proxy_access_log_percent = 101
  }
  expect_failures = [var.proxy_access_log_percent]
}

run "capacity_advice_interval_accept_1" {
  command = plan
  variables {
    capacity_advice_interval = "10m"
  }
}

run "capacity_advice_interval_accept_2" {
  command = plan
  variables {
    capacity_advice_interval = "1h"
  }
}

run "capacity_advice_interval_accept_3" {
  command = plan
  variables {
    capacity_advice_interval = "1h30m"
  }
}

run "capacity_advice_interval_reject_1" {
  command = plan
  variables {
    capacity_advice_interval = ""
  }
  expect_failures = [var.capacity_advice_interval]
}

run "capacity_advice_interval_reject_2" {
  command = plan
  variables {
    capacity_advice_interval = "10"
  }
  expect_failures = [var.capacity_advice_interval]
}

run "capacity_advice_interval_reject_3" {
  command = plan
  variables {
    capacity_advice_interval = "ten minutes"
  }
  expect_failures = [var.capacity_advice_interval]
}

run "capacity_advice_threshold_accept_1" {
  command = plan
  variables {
    capacity_advice_threshold = 0
  }
}

run "capacity_advice_threshold_accept_2" {
  command = plan
  variables {
    capacity_advice_threshold = 0.3
  }
}

run "capacity_advice_threshold_accept_3" {
  command = plan
  variables {
    capacity_advice_threshold = 1
  }
}

run "capacity_advice_threshold_reject_1" {
  command = plan
  variables {
    capacity_advice_threshold = -0.1
  }
  expect_failures = [var.capacity_advice_threshold]
}

run "capacity_advice_threshold_reject_2" {
  command = plan
  variables {
    capacity_advice_threshold = 1.1
  }
  expect_failures = [var.capacity_advice_threshold]
}

run "vm_logs_accept_1" {
  command = plan
  variables {
    vm_logs = "off"
  }
}

run "vm_logs_accept_2" {
  command = plan
  variables {
    vm_logs = "cloud_logging"
  }
}

run "vm_logs_accept_3" {
  command = plan
  variables {
    vm_logs          = "otlp"
    vm_telemetry     = "otlp"
    vm_otlp_endpoint = "http://10.0.0.5:4318"
  }
}

run "vm_logs_reject_1" {
  command = plan
  variables {
    vm_logs = "on"
  }
  expect_failures = [var.vm_logs]
}

run "vm_logs_max_mib_accept_1" {
  command = plan
  variables {
    vm_logs_max_mib = 0
  }
}

run "vm_logs_max_mib_accept_2" {
  command = plan
  variables {
    vm_logs_max_mib = 1
  }
}

run "vm_logs_max_mib_reject_1" {
  command = plan
  variables {
    vm_logs_max_mib = -1
  }
  expect_failures = [var.vm_logs_max_mib]
}

run "vm_logs_severity_accept_1" {
  command = plan
  variables {
    vm_logs_severity = "debug"
  }
}

run "vm_logs_severity_accept_2" {
  command = plan
  variables {
    vm_logs_severity = "info"
  }
}

run "vm_logs_severity_accept_3" {
  command = plan
  variables {
    vm_logs_severity = "warn"
  }
}

run "vm_logs_severity_accept_4" {
  command = plan
  variables {
    vm_logs_severity = "error"
  }
}

run "vm_logs_severity_reject_1" {
  command = plan
  variables {
    vm_logs_severity = "fatal"
  }
  expect_failures = [var.vm_logs_severity]
}

run "vm_otelcol_flavor_accept_1" {
  command = plan
  variables {
    vm_otelcol_flavor = "default"
  }
}

run "vm_otelcol_flavor_accept_2" {
  command = plan
  variables {
    vm_otelcol_flavor = "datadog"
  }
}

run "vm_otelcol_flavor_reject_1" {
  command = plan
  variables {
    vm_otelcol_flavor = "other"
  }
  expect_failures = [var.vm_otelcol_flavor]
}

run "telemetry_accept_1" {
  command = plan
  variables {
    telemetry = "auto"
  }
}

run "telemetry_accept_2" {
  command = plan
  variables {
    telemetry = "gcp"
  }
}

run "telemetry_accept_3" {
  command = plan
  variables {
    telemetry = "off"
  }
}

run "telemetry_reject_1" {
  command = plan
  variables {
    telemetry = "datadog"
  }
  expect_failures = [var.telemetry]
}

run "runtime_attestation_days_accept_1" {
  command = plan
  variables {
    runtime_attestation_days = 1
  }
}

run "runtime_attestation_days_accept_2" {
  command = plan
  variables {
    runtime_attestation_days = 400
  }
}

run "runtime_attestation_days_accept_3" {
  command = plan
  variables {
    runtime_attestation_days = 3650
  }
}

run "runtime_attestation_days_reject_1" {
  command = plan
  variables {
    runtime_attestation_days = 0
  }
  expect_failures = [var.runtime_attestation_days]
}

run "runtime_attestation_days_reject_2" {
  command = plan
  variables {
    runtime_attestation_days = 3651
  }
  expect_failures = [var.runtime_attestation_days]
}

run "runtime_attestation_days_reject_3" {
  command = plan
  variables {
    runtime_attestation_days = 1.5
  }
  expect_failures = [var.runtime_attestation_days]
}

run "events_bigquery_days_accept_1" {
  command = plan
  variables {
    events_bigquery_days = 0
  }
}

run "events_bigquery_days_accept_2" {
  command = plan
  variables {
    events_bigquery_days = 90
  }
}

run "events_bigquery_days_reject_1" {
  command = plan
  variables {
    events_bigquery_days = -1
  }
  expect_failures = [var.events_bigquery_days]
}

run "events_bigquery_days_reject_2" {
  command = plan
  variables {
    events_bigquery_days = 1.5
  }
  expect_failures = [var.events_bigquery_days]
}

run "insights_days_accept_1" {
  command = plan
  variables {
    insights_days = 1
  }
}

run "insights_days_accept_2" {
  command = plan
  variables {
    insights_days = 400
  }
}

run "insights_days_accept_3" {
  command = plan
  variables {
    insights_days = 3650
  }
}

run "insights_days_reject_1" {
  command = plan
  variables {
    insights_days = 0
  }
  expect_failures = [var.insights_days]
}

run "insights_days_reject_2" {
  command = plan
  variables {
    insights_days = 3651
  }
  expect_failures = [var.insights_days]
}

run "insights_days_reject_3" {
  command = plan
  variables {
    insights_days = 1.5
  }
  expect_failures = [var.insights_days]
}

run "insights_refresh_days_accept_1" {
  command = plan
  variables {
    insights_refresh_days = 1
  }
}

run "insights_refresh_days_accept_2" {
  command = plan
  variables {
    insights_refresh_days = 3
  }
}

run "insights_refresh_days_accept_3" {
  command = plan
  variables {
    insights_refresh_days = 60
  }
}

run "insights_refresh_days_reject_1" {
  command = plan
  variables {
    insights_refresh_days = 0
  }
  expect_failures = [var.insights_refresh_days]
}

run "insights_refresh_days_reject_2" {
  command = plan
  variables {
    insights_refresh_days = 61
  }
  expect_failures = [var.insights_refresh_days]
}

run "insights_refresh_days_reject_3" {
  command = plan
  variables {
    insights_refresh_days = 1.5
  }
  expect_failures = [var.insights_refresh_days]
}

run "insights_refresh_long_days_accept_1" {
  command = plan
  variables {
    insights_refresh_long_days = 0
  }
}

run "insights_refresh_long_days_accept_2" {
  command = plan
  variables {
    insights_refresh_long_days = 35
  }
}

run "insights_refresh_long_days_accept_3" {
  command = plan
  variables {
    insights_refresh_long_days = 400
  }
}

run "insights_refresh_long_days_reject_1" {
  command = plan
  variables {
    insights_refresh_long_days = -1
  }
  expect_failures = [var.insights_refresh_long_days]
}

run "insights_refresh_long_days_reject_2" {
  command = plan
  variables {
    insights_refresh_long_days = 401
  }
  expect_failures = [var.insights_refresh_long_days]
}

run "insights_refresh_long_days_reject_3" {
  command = plan
  variables {
    insights_refresh_long_days = 1.5
  }
  expect_failures = [var.insights_refresh_long_days]
}

run "insights_location_accept_1" {
  command = plan
  variables {
    insights_location = ""
  }
}

run "insights_location_accept_2" {
  command = plan
  variables {
    insights_location = "us"
  }
}

run "insights_location_accept_3" {
  command = plan
  variables {
    insights_location = "us-central1"
  }
}

run "insights_location_reject_1" {
  command = plan
  variables {
    insights_location = "US_CENTRAL"
  }
  expect_failures = [var.insights_location]
}

run "insights_location_reject_2" {
  command = plan
  variables {
    insights_location = "us central"
  }
  expect_failures = [var.insights_location]
}

run "registry_mirror_cleanup_days_accept_1" {
  command = plan
  variables {
    registry_mirror_cleanup_days = 0
  }
}

run "registry_mirror_cleanup_days_accept_2" {
  command = plan
  variables {
    registry_mirror_cleanup_days = 30
  }
}

run "registry_mirror_cleanup_days_reject_1" {
  command = plan
  variables {
    registry_mirror_cleanup_days = -1
  }
  expect_failures = [var.registry_mirror_cleanup_days]
}

run "registry_mirror_cleanup_days_reject_2" {
  command = plan
  variables {
    registry_mirror_cleanup_days = 1.5
  }
  expect_failures = [var.registry_mirror_cleanup_days]
}

run "registry_mirror_untagged_days_accept_1" {
  command = plan
  variables {
    registry_mirror_untagged_days = 0
  }
}

run "registry_mirror_untagged_days_accept_2" {
  command = plan
  variables {
    registry_mirror_untagged_days = 7
  }
}

run "registry_mirror_untagged_days_reject_1" {
  command = plan
  variables {
    registry_mirror_untagged_days = -1
  }
  expect_failures = [var.registry_mirror_untagged_days]
}

run "registry_mirror_untagged_days_reject_2" {
  command = plan
  variables {
    registry_mirror_untagged_days = 1.5
  }
  expect_failures = [var.registry_mirror_untagged_days]
}

run "tasks_service_timeout_accept_1" {
  command = plan
  variables {
    tasks_service_timeout = 570
  }
}

run "tasks_service_timeout_accept_2" {
  command = plan
  variables {
    tasks_service_timeout = 600
  }
}

run "tasks_service_timeout_accept_3" {
  command = plan
  variables {
    tasks_service_timeout = 3600
  }
}

run "tasks_service_timeout_reject_1" {
  command = plan
  variables {
    tasks_service_timeout = 569
  }
  expect_failures = [var.tasks_service_timeout]
}

run "tasks_service_timeout_reject_2" {
  command = plan
  variables {
    tasks_service_timeout = 3601
  }
  expect_failures = [var.tasks_service_timeout]
}

run "tasks_service_timeout_reject_3" {
  command = plan
  variables {
    tasks_service_timeout = 600.5
  }
  expect_failures = [var.tasks_service_timeout]
}

run "license_server_url_accept_1" {
  command = plan
  variables {
    license_server_url = "https://license.example.com/v1/lease"
  }
}

run "license_server_url_accept_2" {
  command = plan
  variables {
    license_server_url = "http://localhost:8080/lease"
  }
}

run "license_server_url_reject_1" {
  command = plan
  variables {
    license_server_url = "http://license.example.com/lease"
  }
  expect_failures = [var.license_server_url]
}

run "http_proxy_accept_2" {
  command = plan
  variables {
    egress     = "proxy"
    http_proxy = "http://10.0.0.5:3128"
  }
}

run "http_proxy_reject_1" {
  command = plan
  variables {
    egress     = "proxy"
    http_proxy = ""
  }
  expect_failures = [var.http_proxy]
}

run "http_proxy_accept_3" {
  command = plan
  variables {
    egress     = "proxy"
    http_proxy = "https://10.0.0.5:3128"
  }
}

run "http_proxy_reject_3" {
  command = plan
  variables {
    egress        = "proxy"
    http_proxy    = "https://10.0.0.5:3128"
    strict_egress = "allowlist"
  }
  expect_failures = [var.http_proxy]
}

run "http_proxy_reject_2" {
  command = plan
  variables {
    egress     = "proxy"
    http_proxy = "10.0.0.5:3128"
  }
  expect_failures = [var.http_proxy]
}

run "runner_presets_accept_1" {
  command = plan
  variables {
    runner_presets = {
      small = { labels = "cpu=4/ram=16/family=n2d" }
    }
  }
}

run "runner_presets_accept_2" {
  command = plan
  variables {
    runner_presets = {
      warm = {
        labels = "cpu=4"
        locked = ["cpu"]
        pool   = { size = 1, policy = "predictive", max_usd_month = 50 }
      }
    }
  }
}

run "runner_presets_reject_1" {
  command = plan
  variables {
    runner_presets = {
      warm = { labels = "cpu=4", pool = { size = 1, policy = "dynamic" } }
    }
  }
  expect_failures = [var.runner_presets]
}

run "runner_presets_reject_2" {
  command = plan
  variables {
    runner_presets = {
      warm = { labels = "cpu=4", pool = { size = 1, max_usd_month = -1 } }
    }
  }
  expect_failures = [var.runner_presets]
}

run "worker_pools_accept_1" {
  command = plan
  variables {
    worker_pools = [{
      name           = "lab-1"
      token_secret   = "jobvm-pool-lab"
      allowed_repos  = ["octo-org/app", "octo-org/*"]
      overflow_after = 1800
    }]
  }
}

run "worker_pools_reject_name" {
  command = plan
  variables {
    worker_pools = [{ name = "Lab_1", token_secret = "s" }]
  }
  expect_failures = [var.worker_pools]
}

run "worker_pools_reject_cloud" {
  command = plan
  variables {
    worker_pools = [{ name = "cloud", token_secret = "s" }]
  }
  expect_failures = [var.worker_pools]
}

run "worker_pools_reject_duplicate" {
  command = plan
  variables {
    worker_pools = [
      { name = "lab", token_secret = "s1" },
      { name = "lab", token_secret = "s2" },
    ]
  }
  expect_failures = [var.worker_pools]
}

run "worker_pools_reject_repo" {
  command = plan
  variables {
    worker_pools = [{ name = "lab", token_secret = "s", allowed_repos = ["octo-org"] }]
  }
  expect_failures = [var.worker_pools]
}

run "worker_pools_reject_overflow" {
  command = plan
  variables {
    worker_pools = [{ name = "lab", token_secret = "s", overflow_after = 1801 }]
  }
  expect_failures = [var.worker_pools]
}
