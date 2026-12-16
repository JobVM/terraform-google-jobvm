# --- Registry mirrors -------------------------------------------------------
# Artifact Registry remote repositories (pull-through caches) for public
# registries, in the install project and region. The runner VMs use them
# through a local proxy (a part of the VM agent) that adds the VM service
# account token. Docker falls back to the upstream registry by itself when
# the mirror fails. The language routes (pypi, npm, go, maven) fall back
# in the proxy.

variable "registry_mirrors" {
  description = "Artifact Registry remote repositories (pull-through caches) for the runner VMs: dockerhub, ghcr, quay, k8s (registry.k8s.io), pypi, npm, go, maven. dockerd uses dockerhub; BuildKit containers use all Docker mirrors; pip, uv, npm and go use their mirror. Empty turns the feature off."
  type        = list(string)
  default     = ["dockerhub"]
  validation {
    condition     = length(setsubtract(var.registry_mirrors, ["dockerhub", "ghcr", "quay", "k8s", "pypi", "npm", "go", "maven"])) == 0
    error_message = "registry_mirrors entries must be dockerhub, ghcr, quay, k8s, pypi, npm, go or maven."
  }
}

variable "registry_mirror_cleanup_days" {
  description = "Delete cached versions in the mirror repositories after this number of days. The next pull fetches them again from the upstream. 0 keeps them."
  type        = number
  default     = 30
  validation {
    condition     = var.registry_mirror_cleanup_days >= 0 && floor(var.registry_mirror_cleanup_days) == var.registry_mirror_cleanup_days
    error_message = "registry_mirror_cleanup_days must be a whole number, 0 or more."
  }
}

variable "registry_mirror_untagged_days" {
  description = "Delete untagged cached Docker manifests and layers after this number of days. 0 keeps them."
  type        = number
  default     = 7
  validation {
    condition     = var.registry_mirror_untagged_days >= 0 && floor(var.registry_mirror_untagged_days) == var.registry_mirror_untagged_days
    error_message = "registry_mirror_untagged_days must be a whole number, 0 or more."
  }
}

variable "registry_mirror_scanning" {
  description = "Turn on Artifact Analysis vulnerability scanning for the Docker mirror repositories. It turns on containerscanning.googleapis.com, which is billed per scanned image."
  type        = bool
  default     = false
}

variable "dockerhub_credentials" {
  description = "Optional Docker Hub credentials for the dockerhub mirror: a user name and a Secret Manager secret that holds a Docker Hub access token. Authenticated pulls get the rate limit of the Docker Hub plan. The module grants the Artifact Registry service agent access to the secret. Null pulls from Docker Hub anonymously."
  type = object({
    username  = string
    secret_id = string # the secret ID in var.project_id; the module uses its latest version
  })
  default = null
}

locals {
  # key: the mirror key on the VM (the proxy route), host: the pkg.dev host prefix.
  registry_upstreams = {
    dockerhub = { format = "DOCKER", key = "docker.io", host = "docker", preset = "DOCKER_HUB", uri = "" }
    ghcr      = { format = "DOCKER", key = "ghcr.io", host = "docker", preset = "", uri = "https://ghcr.io" }
    quay      = { format = "DOCKER", key = "quay.io", host = "docker", preset = "", uri = "https://quay.io" }
    k8s       = { format = "DOCKER", key = "registry.k8s.io", host = "docker", preset = "", uri = "https://registry.k8s.io" }
    pypi      = { format = "PYTHON", key = "pypi", host = "python", preset = "PYPI", uri = "" }
    npm       = { format = "NPM", key = "npm", host = "npm", preset = "NPMJS", uri = "" }
    go        = { format = "GO", key = "go", host = "go", preset = "", uri = "https://proxy.golang.org" }
    maven     = { format = "MAVEN", key = "maven", host = "maven", preset = "MAVEN_CENTRAL", uri = "" }
  }
  registry_mirrors = { for k in var.registry_mirrors : k => local.registry_upstreams[k] }
  # The controller passes this to the VMs (metadata jobvm-registry-mirrors).
  registry_mirrors_env = join(",", [
    for k, m in local.registry_mirrors :
    "${m.key}=https://${var.region}-${m.host}.pkg.dev/${var.project_id}/${google_artifact_registry_repository.mirror[k].repository_id}"
  ])
}

resource "google_project_service" "registries" {
  for_each           = toset(concat(length(var.registry_mirrors) > 0 || var.docker_layer_cache || var.controller_image_proxy ? ["artifactregistry.googleapis.com"] : [], length(var.registry_mirrors) > 0 && var.registry_mirror_scanning ? ["containerscanning.googleapis.com"] : []))
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# Upstream credentials: the Artifact Registry service agent reads the secret.
resource "google_secret_manager_secret_iam_member" "registry_dockerhub" {
  count      = var.dockerhub_credentials != null && contains(var.registry_mirrors, "dockerhub") ? 1 : 0
  project    = var.project_id
  secret_id  = var.dockerhub_credentials.secret_id
  role       = "roles/secretmanager.secretAccessor"
  member     = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-artifactregistry.iam.gserviceaccount.com"
  depends_on = [google_project_service.registries]
}

resource "google_artifact_registry_repository" "mirror" {
  for_each      = local.registry_mirrors
  project       = var.project_id
  location      = var.region
  repository_id = "${var.name}-${each.key}"
  description   = "JobVM pull-through cache of ${each.value.uri != "" ? each.value.uri : each.value.preset}"
  format        = each.value.format
  mode          = "REMOTE_REPOSITORY"
  labels        = { jobvm = "registry-mirror" }
  # CMEK (cmek.tf). A change replaces the repository.
  kms_key_name = local.kms_key != "" ? local.kms_key : null

  remote_repository_config {
    description = "JobVM mirror (${each.key})"
    dynamic "docker_repository" {
      for_each = each.value.format == "DOCKER" && each.value.preset != "" ? [1] : []
      content {
        public_repository = each.value.preset
      }
    }
    dynamic "python_repository" {
      for_each = each.value.format == "PYTHON" ? [1] : []
      content {
        public_repository = each.value.preset
      }
    }
    dynamic "npm_repository" {
      for_each = each.value.format == "NPM" ? [1] : []
      content {
        public_repository = each.value.preset
      }
    }
    dynamic "maven_repository" {
      for_each = each.value.format == "MAVEN" ? [1] : []
      content {
        public_repository = each.value.preset
      }
    }
    # A custom upstream URI (ghcr.io, quay.io, registry.k8s.io, the Go proxy).
    dynamic "common_repository" {
      for_each = each.value.uri != "" ? [1] : []
      content {
        uri = each.value.uri
      }
    }
    dynamic "upstream_credentials" {
      for_each = each.key == "dockerhub" && var.dockerhub_credentials != null ? [1] : []
      content {
        username_password_credentials {
          username                = var.dockerhub_credentials.username
          password_secret_version = "projects/${var.project_id}/secrets/${var.dockerhub_credentials.secret_id}/versions/latest"
        }
      }
    }
  }

  dynamic "vulnerability_scanning_config" {
    for_each = each.value.format == "DOCKER" ? [1] : []
    content {
      enablement_config = var.registry_mirror_scanning ? "INHERITED" : "DISABLED"
    }
  }

  cleanup_policy_dry_run = false
  dynamic "cleanup_policies" {
    for_each = var.registry_mirror_cleanup_days > 0 ? [1] : []
    content {
      id     = "delete-old"
      action = "DELETE"
      condition {
        tag_state  = "ANY"
        older_than = "${var.registry_mirror_cleanup_days * 86400}s"
      }
    }
  }
  dynamic "cleanup_policies" {
    for_each = var.registry_mirror_untagged_days > 0 && each.value.format == "DOCKER" ? [1] : []
    content {
      id     = "delete-untagged"
      action = "DELETE"
      condition {
        tag_state  = "UNTAGGED"
        older_than = "${var.registry_mirror_untagged_days * 86400}s"
      }
    }
  }

  depends_on = [google_project_service.registries, google_secret_manager_secret_iam_member.registry_dockerhub, google_kms_crypto_key_iam_member.agents]
}

# The runner VMs read the mirror repositories only. They cannot push.
resource "google_artifact_registry_repository_iam_member" "runner_mirror" {
  for_each   = local.registry_mirrors
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.mirror[each.key].name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.runner.email}"
}
