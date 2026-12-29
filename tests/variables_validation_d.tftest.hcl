# The validation of the variables in variables.tf (part 4: keys, eBPF, caches, serverless, mirrors, zones and objects). Each variable has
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

run "agent_delivery_accept_1" {
  command = plan
  variables {
    agent_delivery = "gzip"
  }
}

run "agent_delivery_accept_2" {
  command = plan
  variables {
    agent_delivery = "direct"
  }
}

run "agent_delivery_reject_1" {
  command = plan
  variables {
    agent_delivery = "zip"
  }
  expect_failures = [var.agent_delivery]
}

run "agent_delivery_reject_2" {
  command = plan
  variables {
    agent_delivery = ""
  }
  expect_failures = [var.agent_delivery]
}

run "build_records_accept_1" {
  command = plan
  variables {
    build_records = []
  }
}

run "build_records_accept_2" {
  command = plan
  variables {
    build_records = ["gradle", "bazel", "turbo", "go"]
  }
}

run "build_records_reject_1" {
  command = plan
  variables {
    build_records = ["maven"]
  }
  expect_failures = [var.build_records]
}

run "build_records_reject_2" {
  command = plan
  variables {
    build_records = ["gradle", "make"]
  }
  expect_failures = [var.build_records]
}

run "kms_key_accept_1" {
  command = plan
  variables {
    kms_key = null
  }
}

run "kms_key_accept_2" {
  command = plan
  variables {
    kms_key = "projects/p/locations/us-central1/keyRings/r/cryptoKeys/k"
  }
}

run "kms_key_accept_3" {
  command = plan
  variables {
    kms_key = "projects/p/locations/us-central1/keyRings/r/cryptoKeys/k-2"
  }
}

run "kms_key_reject_1" {
  command = plan
  variables {
    kms_key = "projects/p/locations/us-central1/keyRings/r/cryptoKeys/k/cryptoKeyVersions/1"
  }
  expect_failures = [var.kms_key]
}

run "kms_key_reject_2" {
  command = plan
  variables {
    kms_key = "projects/p/locations/europe-west1/keyRings/r/cryptoKeys/k"
  }
  expect_failures = [var.kms_key]
}

run "kms_key_reject_3" {
  command = plan
  variables {
    kms_key = "not-a-key"
  }
  expect_failures = [var.kms_key]
}

run "billing_export_table_accept_1" {
  command = plan
  variables {
    billing_export_table = ""
  }
}

run "billing_export_table_accept_2" {
  command = plan
  variables {
    billing_export_table = "gcp_billing_export_v1_ABC123"
  }
}

run "billing_export_table_reject_1" {
  command = plan
  variables {
    billing_export_table = "my-table"
  }
  expect_failures = [var.billing_export_table]
}

run "billing_export_table_reject_2" {
  command = plan
  variables {
    billing_export_table = "a.b"
  }
  expect_failures = [var.billing_export_table]
}

run "billing_export_table_accept_3" {
  command = plan
  variables {
    billing_export_table = "admin-project.billing_export.gcp_billing_export_resource_v1_ABC123"
  }
}

run "billing_export_table_accept_4" {
  command = plan
  variables {
    billing_export_table = "example.com:admin-project.billing_export.billing_rows"
  }
}

run "billing_export_table_reject_3" {
  command = plan
  variables {
    billing_export_table = "admin-project.billing_export."
  }
  expect_failures = [var.billing_export_table]
}

run "billing_export_table_reject_4" {
  command = plan
  variables {
    billing_export_table = "Admin_Project.billing_export.t"
  }
  expect_failures = [var.billing_export_table]
}

run "billing_export_access_accept_1" {
  command = plan
  variables {
    billing_export_access = "authorized_view"
  }
}

run "billing_export_access_reject_1" {
  command = plan
  variables {
    billing_export_access = "authorized"
  }
  expect_failures = [var.billing_export_access]
}

run "billing_export_partition_accept_1" {
  command = plan
  variables {
    billing_export_partition = "export_time"
  }
}

run "billing_export_partition_reject_1" {
  command = plan
  variables {
    billing_export_partition = "usage_start_time"
  }
  expect_failures = [var.billing_export_partition]
}

run "docker_layer_cache_fork_writes_accept_1" {
  command = plan
  variables {
    docker_layer_cache_fork_writes = false
    docker_layer_cache_gate        = true
  }
}

run "docker_layer_cache_fork_writes_accept_2" {
  command = plan
  variables {
    docker_layer_cache_fork_writes = true
    docker_layer_cache_gate        = true
  }
}

run "docker_layer_cache_fork_writes_reject_1" {
  command = plan
  variables {
    docker_layer_cache_fork_writes = true
  }
  expect_failures = [var.docker_layer_cache_fork_writes]
}

run "docker_layer_cache_ref_days_accept_1" {
  command = plan
  variables {
    docker_layer_cache_ref_days = 0
  }
}

run "docker_layer_cache_ref_days_accept_2" {
  command = plan
  variables {
    docker_layer_cache_ref_days = 7
  }
}

run "docker_layer_cache_ref_days_reject_1" {
  command = plan
  variables {
    docker_layer_cache_ref_days = -1
  }
  expect_failures = [var.docker_layer_cache_ref_days]
}

run "docker_layer_cache_ref_days_reject_2" {
  command = plan
  variables {
    docker_layer_cache_ref_days = -0.5
  }
  expect_failures = [var.docker_layer_cache_ref_days]
}

run "docker_layer_cache_days_accept_1" {
  command = plan
  variables {
    docker_layer_cache_days = 0
  }
}

run "docker_layer_cache_days_accept_2" {
  command = plan
  variables {
    docker_layer_cache_days = 14
  }
}

run "docker_layer_cache_days_reject_1" {
  command = plan
  variables {
    docker_layer_cache_days = -1
  }
  expect_failures = [var.docker_layer_cache_days]
}

run "docker_layer_cache_days_reject_2" {
  command = plan
  variables {
    docker_layer_cache_days = -30
  }
  expect_failures = [var.docker_layer_cache_days]
}

run "docker_layer_cache_untagged_days_accept_1" {
  command = plan
  variables {
    docker_layer_cache_untagged_days = 0
  }
}

run "docker_layer_cache_untagged_days_accept_2" {
  command = plan
  variables {
    docker_layer_cache_untagged_days = 2
  }
}

run "docker_layer_cache_untagged_days_reject_1" {
  command = plan
  variables {
    docker_layer_cache_untagged_days = -1
  }
  expect_failures = [var.docker_layer_cache_untagged_days]
}

run "docker_layer_cache_untagged_days_reject_2" {
  command = plan
  variables {
    docker_layer_cache_untagged_days = -2
  }
  expect_failures = [var.docker_layer_cache_untagged_days]
}

run "docker_layer_cache_keep_recent_accept_1" {
  command = plan
  variables {
    docker_layer_cache_keep_recent = 0
  }
}

run "docker_layer_cache_keep_recent_accept_2" {
  command = plan
  variables {
    docker_layer_cache_keep_recent = 5
  }
}

run "docker_layer_cache_keep_recent_reject_1" {
  command = plan
  variables {
    docker_layer_cache_keep_recent = -1
  }
  expect_failures = [var.docker_layer_cache_keep_recent]
}

run "docker_layer_cache_keep_recent_reject_2" {
  command = plan
  variables {
    docker_layer_cache_keep_recent = -3
  }
  expect_failures = [var.docker_layer_cache_keep_recent]
}

run "ebpf_profiles_days_accept_1" {
  command = plan
  variables {
    ebpf_profiles_days = 1
  }
}

run "ebpf_profiles_days_accept_2" {
  command = plan
  variables {
    ebpf_profiles_days = 30
  }
}

run "ebpf_profiles_days_accept_3" {
  command = plan
  variables {
    ebpf_profiles_days = 3650
  }
}

run "ebpf_profiles_days_reject_1" {
  command = plan
  variables {
    ebpf_profiles_days = 0
  }
  expect_failures = [var.ebpf_profiles_days]
}

run "ebpf_profiles_days_reject_2" {
  command = plan
  variables {
    ebpf_profiles_days = 3651
  }
  expect_failures = [var.ebpf_profiles_days]
}

run "ebpf_profiles_days_reject_3" {
  command = plan
  variables {
    ebpf_profiles_days = 1.5
  }
  expect_failures = [var.ebpf_profiles_days]
}

run "ebpf_file_limits_kib_accept_1" {
  command = plan
  variables {
    ebpf_file_limits_kib = {}
  }
}

run "ebpf_file_limits_kib_accept_2" {
  command = plan
  variables {
    ebpf_file_limits_kib = { net = 1, build = 65536 }
  }
}

run "ebpf_file_limits_kib_reject_1" {
  command = plan
  variables {
    ebpf_file_limits_kib = { net = 0 }
  }
  expect_failures = [var.ebpf_file_limits_kib]
}

run "ebpf_file_limits_kib_reject_2" {
  command = plan
  variables {
    ebpf_file_limits_kib = { steps = 65537 }
  }
  expect_failures = [var.ebpf_file_limits_kib]
}

run "ebpf_file_limits_kib_reject_3" {
  command = plan
  variables {
    ebpf_file_limits_kib = { profile = 1.5 }
  }
  expect_failures = [var.ebpf_file_limits_kib]
}

run "proxy_zones_accept_1" {
  command = plan
  variables {
    proxy_zones = []
  }
}

run "proxy_zones_accept_2" {
  command = plan
  variables {
    proxy_zones = ["us-central1-a", "us-central1-b"]
  }
}

run "proxy_zones_reject_1" {
  command = plan
  variables {
    proxy_zones = ["us-central1-a"]
  }
  expect_failures = [var.proxy_zones]
}

run "proxy_zones_reject_2" {
  command = plan
  variables {
    proxy_zones = ["us-central1-a", "us-central1-b", "us-central1-c"]
  }
  expect_failures = [var.proxy_zones]
}

run "insights_actor_accept_1" {
  command = plan
  variables {
    insights_actor = "full"
  }
}

run "insights_actor_accept_2" {
  command = plan
  variables {
    insights_actor = "hash"
  }
}

run "insights_actor_accept_3" {
  command = plan
  variables {
    insights_actor = "off"
  }
}

run "insights_actor_reject_1" {
  command = plan
  variables {
    insights_actor = "none"
  }
  expect_failures = [var.insights_actor]
}

run "insights_actor_reject_2" {
  command = plan
  variables {
    insights_actor = ""
  }
  expect_failures = [var.insights_actor]
}

run "gateway_ebpf_top_destinations_accept_1" {
  command = plan
  variables {
    gateway_ebpf_top_destinations = 1
  }
}

run "gateway_ebpf_top_destinations_accept_2" {
  command = plan
  variables {
    gateway_ebpf_top_destinations = 500
  }
}

run "gateway_ebpf_top_destinations_reject_1" {
  command = plan
  variables {
    gateway_ebpf_top_destinations = 0
  }
  expect_failures = [var.gateway_ebpf_top_destinations]
}

run "gateway_ebpf_top_destinations_reject_2" {
  command = plan
  variables {
    gateway_ebpf_top_destinations = 501
  }
  expect_failures = [var.gateway_ebpf_top_destinations]
}

run "gateway_ebpf_top_sources_accept_1" {
  command = plan
  variables {
    gateway_ebpf_top_sources = 1
  }
}

run "gateway_ebpf_top_sources_accept_2" {
  command = plan
  variables {
    gateway_ebpf_top_sources = 1000
  }
}

run "gateway_ebpf_top_sources_reject_1" {
  command = plan
  variables {
    gateway_ebpf_top_sources = 0
  }
  expect_failures = [var.gateway_ebpf_top_sources]
}

run "gateway_ebpf_top_sources_reject_2" {
  command = plan
  variables {
    gateway_ebpf_top_sources = 1001
  }
  expect_failures = [var.gateway_ebpf_top_sources]
}

run "gateway_ebpf_args_accept_1" {
  command = plan
  variables {
    gateway_ebpf_args = ""
  }
}

run "gateway_ebpf_args_accept_2" {
  command = plan
  variables {
    gateway_ebpf_args = "--port=80,443 -v /tmp:x.y"
  }
}

run "gateway_ebpf_args_reject_1" {
  command = plan
  variables {
    gateway_ebpf_args = "a;b"
  }
  expect_failures = [var.gateway_ebpf_args]
}

run "gateway_ebpf_args_reject_2" {
  command = plan
  variables {
    gateway_ebpf_args = "$(id)"
  }
  expect_failures = [var.gateway_ebpf_args]
}

run "gateway_ebpf_args_reject_3" {
  command = plan
  variables {
    gateway_ebpf_args = "a|b"
  }
  expect_failures = [var.gateway_ebpf_args]
}

run "existing_overflow_subnetworks_accept_1" {
  command = plan
  variables {
    existing_overflow_subnetworks = {}
  }
}

run "existing_overflow_subnetworks_accept_2" {
  command = plan
  variables {
    existing_overflow_subnetworks = { europe-west1 = "sub-eu" }
  }
}

run "registry_mirrors_accept_1" {
  command = plan
  variables {
    registry_mirrors = []
  }
}

run "registry_mirrors_accept_2" {
  command = plan
  variables {
    registry_mirrors = ["dockerhub", "ghcr", "quay", "k8s", "pypi", "npm", "go", "maven"]
  }
}

run "registry_mirrors_reject_1" {
  command = plan
  variables {
    registry_mirrors = ["docker"]
  }
  expect_failures = [var.registry_mirrors]
}

run "registry_mirrors_reject_2" {
  command = plan
  variables {
    registry_mirrors = ["dockerhub", "gcr"]
  }
  expect_failures = [var.registry_mirrors]
}

run "self_nat_next_hop_accept_1" {
  command = plan
  variables {
    self_nat_next_hop = "ilb"
  }
}

run "self_nat_next_hop_accept_2" {
  command = plan
  variables {
    self_nat_next_hop = "ecmp"
  }
}

run "self_nat_next_hop_reject_1" {
  command = plan
  variables {
    self_nat_next_hop = "nat"
  }
  expect_failures = [var.self_nat_next_hop]
}

run "self_nat_next_hop_reject_2" {
  command = plan
  variables {
    self_nat_next_hop = ""
  }
  expect_failures = [var.self_nat_next_hop]
}

run "serverless_min_instances_accept_1" {
  command = plan
  variables {
    serverless_min_instances = 0
  }
}

run "serverless_min_instances_accept_2" {
  command = plan
  variables {
    serverless_min_instances = 50
  }
}

run "serverless_min_instances_reject_1" {
  command = plan
  variables {
    serverless_min_instances = -1
  }
  expect_failures = [var.serverless_min_instances]
}

run "serverless_min_instances_reject_2" {
  command = plan
  variables {
    serverless_min_instances = 51
  }
  expect_failures = [var.serverless_min_instances]
}

run "serverless_retry_min_backoff_accept_1" {
  command = plan
  variables {
    serverless_retry_min_backoff = "1s"
  }
}

run "serverless_retry_min_backoff_accept_2" {
  command = plan
  variables {
    serverless_retry_min_backoff = "0.5s"
  }
}

run "serverless_retry_min_backoff_accept_3" {
  command = plan
  variables {
    serverless_retry_min_backoff = "10s"
  }
}

run "serverless_retry_min_backoff_reject_1" {
  command = plan
  variables {
    serverless_retry_min_backoff = "1"
  }
  expect_failures = [var.serverless_retry_min_backoff]
}

run "serverless_retry_min_backoff_reject_2" {
  command = plan
  variables {
    serverless_retry_min_backoff = "1m"
  }
  expect_failures = [var.serverless_retry_min_backoff]
}

run "serverless_retry_min_backoff_reject_3" {
  command = plan
  variables {
    serverless_retry_min_backoff = "-1s"
  }
  expect_failures = [var.serverless_retry_min_backoff]
}

run "serverless_retry_max_backoff_accept_1" {
  command = plan
  variables {
    serverless_retry_max_backoff = "1s"
  }
}

run "serverless_retry_max_backoff_accept_2" {
  command = plan
  variables {
    serverless_retry_max_backoff = "10s"
  }
}

run "serverless_retry_max_backoff_accept_3" {
  command = plan
  variables {
    serverless_retry_max_backoff = "0.5s"
  }
}

run "serverless_retry_max_backoff_reject_1" {
  command = plan
  variables {
    serverless_retry_max_backoff = "10"
  }
  expect_failures = [var.serverless_retry_max_backoff]
}

run "serverless_retry_max_backoff_reject_2" {
  command = plan
  variables {
    serverless_retry_max_backoff = "1m"
  }
  expect_failures = [var.serverless_retry_max_backoff]
}

run "serverless_retry_max_backoff_reject_3" {
  command = plan
  variables {
    serverless_retry_max_backoff = "s"
  }
  expect_failures = [var.serverless_retry_max_backoff]
}

run "serverless_shapes_accept_1" {
  command = plan
  variables {
    serverless_shapes = { "1cpu" = { cpu = 1, memory_gb = 2 } }
  }
}

run "serverless_shapes_accept_2" {
  command = plan
  variables {
    serverless_shapes = { big-8 = { cpu = 8, memory_gb = 16 } }
  }
}

run "serverless_shapes_reject_1" {
  command = plan
  variables {
    serverless_shapes = { "3cpu" = { cpu = 3, memory_gb = 6 } }
  }
  expect_failures = [var.serverless_shapes]
}

run "serverless_shapes_reject_2" {
  command = plan
  variables {
    serverless_shapes = { "Big" = { cpu = 2, memory_gb = 4 } }
  }
  expect_failures = [var.serverless_shapes]
}

run "serverless_shapes_reject_3" {
  command = plan
  variables {
    serverless_shapes = { "a-very-long-shape-name-over-twenty" = { cpu = 2, memory_gb = 4 } }
  }
  expect_failures = [var.serverless_shapes]
}

run "tasks_service_dispatches_accept_1" {
  command = plan
  variables {
    tasks_service_dispatches = 1
  }
}

run "tasks_service_dispatches_accept_2" {
  command = plan
  variables {
    tasks_service_dispatches = 5000
  }
}

run "tasks_service_dispatches_reject_1" {
  command = plan
  variables {
    tasks_service_dispatches = 0
  }
  expect_failures = [var.tasks_service_dispatches]
}

run "tasks_service_dispatches_reject_2" {
  command = plan
  variables {
    tasks_service_dispatches = 5001
  }
  expect_failures = [var.tasks_service_dispatches]
}

run "tasks_service_dispatches_reject_3" {
  command = plan
  variables {
    tasks_service_dispatches = 1.5
  }
  expect_failures = [var.tasks_service_dispatches]
}

run "images_accept_1" {
  command = plan
  variables {
    images = {}
  }
}

run "images_accept_2" {
  command = plan
  variables {
    images = { small = "us-docker.pkg.dev/p/r/small:1" }
  }
}

run "images_accept_3" {
  command = plan
  variables {
    images = { big = { path = "r/img:1", min_disk_gb = 50 } }
  }
}

run "images_reject_1" {
  command = plan
  variables {
    images = { default = "r/img:1" }
  }
  expect_failures = [var.images]
}

run "images_reject_2" {
  command = plan
  variables {
    images = { Big = "r/img:1" }
  }
  expect_failures = [var.images]
}

run "images_reject_3" {
  command = plan
  variables {
    images = { x = "noslash" }
  }
  expect_failures = [var.images]
}

run "images_reject_4" {
  command = plan
  variables {
    images = { x = {} }
  }
  expect_failures = [var.images]
}

run "images_reject_5" {
  command = plan
  variables {
    images = { x = { bad = "r/img" } }
  }
  expect_failures = [var.images]
}

run "ebpf_max_spans_accept_1" {
  command = plan
  variables {
    ebpf_max_spans = 0
  }
}

run "ebpf_max_spans_accept_2" {
  command = plan
  variables {
    ebpf_max_spans = 20000
  }
}

run "ebpf_max_spans_reject_1" {
  command = plan
  variables {
    ebpf_max_spans = -1
  }
  expect_failures = [var.ebpf_max_spans]
}

run "ebpf_max_spans_reject_2" {
  command = plan
  variables {
    ebpf_max_spans = 20001
  }
  expect_failures = [var.ebpf_max_spans]
}

run "ebpf_flush_seconds_accept_1" {
  command = plan
  variables {
    ebpf_flush_seconds = 5
  }
}

run "ebpf_flush_seconds_accept_2" {
  command = plan
  variables {
    ebpf_flush_seconds = 600
  }
}

run "ebpf_flush_seconds_reject_1" {
  command = plan
  variables {
    ebpf_flush_seconds = 4
  }
  expect_failures = [var.ebpf_flush_seconds]
}

run "ebpf_flush_seconds_reject_2" {
  command = plan
  variables {
    ebpf_flush_seconds = 601
  }
  expect_failures = [var.ebpf_flush_seconds]
}

run "ebpf_argv_accept_1" {
  command = plan
  variables {
    ebpf_argv = "redacted"
  }
}

run "ebpf_argv_accept_2" {
  command = plan
  variables {
    ebpf_argv = "none"
  }
}

run "ebpf_argv_accept_3" {
  command = plan
  variables {
    ebpf_argv = "full"
  }
}

run "ebpf_argv_reject_1" {
  command = plan
  variables {
    ebpf_argv = "all"
  }
  expect_failures = [var.ebpf_argv]
}

run "ebpf_argv_reject_2" {
  command = plan
  variables {
    ebpf_argv = ""
  }
  expect_failures = [var.ebpf_argv]
}

run "existing_overflow_subnetworks_accept_3" {
  command = plan
  variables {
    existing_subnetwork           = "sub-main"
    overflow_regions              = ["europe-west1"]
    existing_overflow_subnetworks = { europe-west1 = "sub-eu" }
  }
}

run "existing_overflow_subnetworks_reject_1" {
  command = plan
  variables {
    existing_subnetwork           = "sub-main"
    overflow_regions              = ["europe-west1"]
    existing_overflow_subnetworks = {}
  }
  expect_failures = [var.existing_overflow_subnetworks]
}

run "existing_overflow_subnetworks_reject_2" {
  command = plan
  variables {
    existing_subnetwork           = "sub-main"
    overflow_regions              = ["europe-west1", "asia-east1"]
    existing_overflow_subnetworks = { europe-west1 = "sub-eu" }
  }
  expect_failures = [var.existing_overflow_subnetworks]
}

run "kms_key_reject_4" {
  command = plan
  variables {
    kms_key          = "projects/p/locations/us-central1/keyRings/r/cryptoKeys/k"
    overflow_regions = ["europe-west1"]
  }
  expect_failures = [var.kms_key]
}
