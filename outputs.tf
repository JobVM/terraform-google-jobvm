output "webhook_url" {
  description = "Set this URL as the GitHub App (or repository) webhook URL. Event: Workflow jobs."
  value       = "${google_cloud_run_v2_service.run["controller"].uri}/webhook"
}

output "webhook_secret_id" {
  description = "The Secret Manager secret with the webhook secret. Read it with: gcloud secrets versions access latest --secret=<id>"
  value       = google_secret_manager_secret.webhook.secret_id
}

output "cache_bucket" {
  description = "The GCS bucket for the transparent cache."
  value       = var.enable_cache ? google_storage_bucket.cache[0].name : null
}

output "runner_service_account" {
  description = "The identity of the runner VMs. Grant it the access that your CI jobs need."
  value       = google_service_account.runner.email
}

output "gitlab_runner_service_account" {
  description = "The identity of the GitLab VMs (gitlab.tf). Null without gitlab."
  value       = local.gitlab_on ? google_service_account.gitlab_runner[0].email : null
}

output "controller_service_account" {
  description = "The e-mail address of the service account of the controller."
  value       = google_service_account.controller.email
}

output "nat_ips" {
  description = "Static egress IPs (when nat_ip_count > 0). Add them to allow lists."
  value       = google_compute_address.nat[*].address
}

output "artifacts_bucket" {
  description = "Upload jobvm-cache/<version>/jobvm-cache-{x64,arm64}.tar.gz here."
  value       = google_storage_bucket.artifacts.name
}

output "setup_url" {
  description = "Open this page in a browser to create the GitHub App. The page selects the owner from allowed_owners. The token is after # (a browser does not send it in the request, so the request log does not keep it) and is valid for 24 h after the apply."
  value       = local.manifest_mode ? "https://${var.name}-controller-${data.google_project.this.number}.${var.region}.run.app/setup#token=${random_password.setup_token[0].result}" : null
  sensitive   = true
}

output "billing_export_dataset" {
  description = "The BigQuery dataset for the billing export, or null. Turn on the export in the billing account."
  value       = var.billing_export_dataset != "" ? "${var.project_id}.${google_bigquery_dataset.billing[0].dataset_id}" : null
}

output "dashboards" {
  description = "The dashboard files (the dashboards folder of the module) that become Cloud Monitoring dashboards. Empty when enable_dashboards is false."
  value       = sort(tolist(local.dashboard_files))
}
