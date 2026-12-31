# The dashboards and the no_webhook alert select the data of this
# install only. Each selector of a controller metric in a
# dashboard query has jobvm_install (var.name). Each selector of the
# Compute Engine uptime metric has the VM label jobvm-install. The
# metrics of the VMs, the cache server and the egress gateways have no
# install label and stay as they are. An offline plan with mock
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
  alerts                  = {}
}

run "dashboard_install_label" {
  command = plan
  variables {
    name = "jobvm-byo"
  }

  assert {
    condition     = length(google_monitoring_dashboard.jobvm) == 8
    error_message = "the test needs all 8 dashboards"
  }
  # No bare selector of a controller metric: each controller metric name
  # (each jobvm_ name that is not a VM, cache server or gateway metric) is
  # followed by {jobvm_install="jobvm-byo".
  assert {
    condition = alltrue([for q in flatten([for d in google_monitoring_dashboard.jobvm : [
      for t in jsondecode(d.dashboard_json).mosaicLayout.tiles : [for ds in t.widget.xyChart.dataSets : ds.timeSeriesQuery.prometheusQuery]]]) :
      length([for n in regexall("jobvm_[a-z0-9_]+", q) : n if n != "jobvm_install" &&
      !can(regex("^jobvm_(gateway_|cache_(block_lists|bytes|download_bytes|download_stall_restarts|lookups|restore_milliseconds|restores|saves|tool_|type_lookups|upload_bytes)|vm_(phase_seconds|cpu_|memory_|load1|disk_|filesystem_|network_|container_))", n))]) ==
      length(regexall("jobvm_[a-z0-9_]+\\{jobvm_install=\"jobvm-byo\"[,}]", q))
    ])
    error_message = "each selector of a controller metric in a dashboard query must have jobvm_install=\"jobvm-byo\""
  }
  # The check above has something to check.
  assert {
    condition     = length(flatten([for d in google_monitoring_dashboard.jobvm : regexall("jobvm_install=", d.dashboard_json)])) >= 58
    error_message = "the dashboards must have at least 58 install matchers (the controller selectors of 2026-11-29)"
  }
  # Each selector of the uptime metric has the VM label of this install.
  assert {
    condition = alltrue([for q in flatten([for d in google_monitoring_dashboard.jobvm : [
      for t in jsondecode(d.dashboard_json).mosaicLayout.tiles : [for ds in t.widget.xyChart.dataSets : ds.timeSeriesQuery.prometheusQuery]]]) :
      length(regexall("instance_uptime\\{", q)) == length(regexall("instance_uptime\\{[^}]*\"metadata_user_jobvm-install\"=\"jobvm-byo\"[,}]", q))
    ])
    error_message = "each selector of instance_uptime in a dashboard must have \"metadata_user_jobvm-install\"=\"jobvm-byo\""
  }
  assert {
    condition     = jsondecode(google_monitoring_dashboard.jobvm["jobvm-fleet.json"].dashboard_json).mosaicLayout.tiles[0].widget.xyChart.dataSets[0].timeSeriesQuery.prometheusQuery == "sum by (status) (max without (instance) (jobvm_vms{jobvm_install=\"jobvm-byo\"}))"
    error_message = "a bare controller metric must get {jobvm_install=\"jobvm-byo\"}"
  }
  assert {
    condition     = jsondecode(google_monitoring_dashboard.jobvm["jobvm-fleet.json"].dashboard_json).mosaicLayout.tiles[1].widget.xyChart.dataSets[0].timeSeriesQuery.prometheusQuery == "sum by (machine_type) (max without (instance) (jobvm_vms{jobvm_install=\"jobvm-byo\", status=\"RUNNING\"}))"
    error_message = "a selector with labels must get jobvm_install=\"jobvm-byo\" first"
  }
  assert {
    condition     = jsondecode(google_monitoring_dashboard.jobvm["jobvm-vm.json"].dashboard_json).mosaicLayout.tiles[0].widget.xyChart.dataSets[0].timeSeriesQuery.prometheusQuery == "1 - avg by (instance, vcs_owner_name, vcs_repository_name) (jobvm_vm_cpu_utilization_ratio{state=\"idle\"})"
    error_message = "a VM metric must stay as it is (no install label)"
  }
  # The cache server stall restarts are a VM metric (no install label).
  # The decision events github.budget and vm.boot_degraded are a
  # controller metric (jobvm_events_total).
  assert {
    condition = contains(flatten([for t in jsondecode(google_monitoring_dashboard.jobvm["jobvm-cache.json"].dashboard_json).mosaicLayout.tiles :
    [for ds in t.widget.xyChart.dataSets : ds.timeSeriesQuery.prometheusQuery]]), "sum by (read) (rate(jobvm_cache_download_stall_restarts_total[5m])) * 3600")
    error_message = "the stall restart panel must stay as it is (no install label)"
  }
  assert {
    condition = alltrue([for e in ["github.budget", "vm.boot_degraded"] : contains(flatten([for t in jsondecode(google_monitoring_dashboard.jobvm["jobvm-failures.json"].dashboard_json).mosaicLayout.tiles :
    [for ds in t.widget.xyChart.dataSets : ds.timeSeriesQuery.prometheusQuery]]), "sum by (reason) (rate(jobvm_events_total{jobvm_install=\"jobvm-byo\", event=\"${e}\"}[5m])) * 3600")])
    error_message = "the github.budget and vm.boot_degraded panels must select jobvm_install=\"jobvm-byo\""
  }
  assert {
    condition     = google_monitoring_alert_policy.no_webhook[0].conditions[0].condition_prometheus_query_language[0].query == "count(compute_googleapis_com:instance_uptime{monitored_resource=\"gce_instance\", metadata_user_jobvm=\"runner\", \"metadata_user_jobvm-install\"=\"jobvm-byo\"}) > 0 unless on() sum(increase(jobvm_webhooks_total{jobvm_install=\"jobvm-byo\", event=\"workflow_job\"}[3h])) > 0"
    error_message = "the no_webhook alert must count the VMs of the install jobvm-byo only"
  }
}

run "dashboard_install_default" {
  command = plan

  assert {
    condition     = jsondecode(google_monitoring_dashboard.jobvm["jobvm-latency.json"].dashboard_json).mosaicLayout.tiles[0].widget.xyChart.dataSets[0].timeSeriesQuery.prometheusQuery == "histogram_quantile(0.5, sum by (le) (rate(jobvm_job_queue_duration_seconds_bucket{jobvm_install=\"jobvm\"}[5m])))"
    error_message = "the default install must select jobvm_install=\"jobvm\""
  }
  # A VM without the label belongs to the default install.
  assert {
    condition     = google_monitoring_alert_policy.no_webhook[0].conditions[0].condition_prometheus_query_language[0].query == "count(compute_googleapis_com:instance_uptime{monitored_resource=\"gce_instance\", metadata_user_jobvm=\"runner\", \"metadata_user_jobvm-install\"=~\"jobvm|\"}) > 0 unless on() sum(increase(jobvm_webhooks_total{jobvm_install=\"jobvm\", event=\"workflow_job\"}[3h])) > 0"
    error_message = "the no_webhook alert of the default install must count its VMs, also a VM without the label"
  }
}
