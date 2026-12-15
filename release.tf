# The public JobVM release (https://jobvm.dev/docs/upgrade).
#
# A release has three parts:
#   - the controller image: ghcr.io/jobvm/controller@DIGEST (the primary
#     source), with the same digest in the mirrors docker.io/jobvm/controller
#     and quay.io/jobvm/controller. scripts/module-release.sh writes the
#     digest into the default of controller_image_digest;
#   - the release assets of the GitHub release vVERSION of the public
#     module repository: the bundles, the gateway eBPF binary and the
#     manifest SHA256SUMS (scripts/release.sh). The CLI archives are in
#     the release of the public CLI repository jobvm/cli;
#   - the runner image families in the image project (GCE images: Compute
#     Engine has no other image source).
#
# With the defaults, an install needs no customer build: Cloud Run pulls
# the public image from ghcr.io (or, with controller_image_proxy, through
# an Artifact Registry remote repository in the project), the controller
# copies the bundles of its version from the release assets into the
# artifacts bucket (bundlemirror.go), and the runner VMs use the public
# JobVM image family.

variable "release_base_url" {
  description = "The public JobVM release location. The artifacts bucket can have no jobvm-cache or jobvm-otelcol bundle, or no gateway eBPF binary (gateway_ebpf), of the install version. Then the controller copies the file from the release and checks it with the SHA-256 manifest. A URL that ends with /releases/download is a GitHub release: the files are BASE/vVERSION/FILE (the release assets). Any other URL is a folder: BASE/VERSION/PATH. Empty: no copy, and you upload the bundles yourself. The module also reads runner-images.json for the default runner images from this location."
  type        = string
  default     = "https://github.com/jobvm/terraform-google-jobvm/releases/download"
  validation {
    condition     = var.release_base_url == "" || can(regex("^https://[^/]+(/.*)?$", var.release_base_url))
    error_message = "release_base_url must be empty or an https:// URL."
  }
}

variable "bundle_hash_check" {
  description = "The bundle hash check on the runner VMs (https://jobvm.dev/docs/security, \"Bundle hash check\"). The controller reads the release manifest of its version (pinned in the signed controller image) and gives each VM the SHA-256 of each bundle. The VM refuses a bundle with another SHA-256 (a changed object in the artifacts bucket). This setting tells what the VM does with a bundle that has no release hash (your own upload, another version folder, or a controller with no manifest pin): enforce refuses it, warn uses it with a warning, off turns the check off. auto (the default) is enforce for a release controller with release_base_url, else warn."
  type        = string
  default     = "auto"
  validation {
    condition     = contains(["auto", "enforce", "warn", "off"], var.bundle_hash_check)
    error_message = "bundle_hash_check must be auto, enforce, warn or off."
  }
}

variable "controller_image_digest" {
  description = "The digest (sha256:...) of the public controller image of this module release. scripts/module-release.sh sets the default in each module release. Do not set it: set controller_image for your own image. A copy of the module that is not a release has no digest; then controller_image is required."
  type        = string
  default     = "sha256:8063c7775e2fba29857cec759024ec7ffb44cb3ee25d07bd46074a4664cf7bd6"
  validation {
    condition     = var.controller_image_digest == "" || can(regex("^sha256:[0-9a-f]{64}$", var.controller_image_digest))
    error_message = "controller_image_digest must be empty or sha256: and 64 lower case hex digits."
  }
  validation {
    condition     = var.controller_image != "" || var.jobvm_version == "dev" || var.controller_image_digest != ""
    error_message = "This copy of the module is not a release: it has no controller_image_digest. Set controller_image, or use a module release (jobvm/terraform-google-jobvm, tag vVERSION)."
  }
}

variable "controller_image_proxy" {
  description = "Pull the controller image through an Artifact Registry remote repository (NAME-images, upstream https://ghcr.io) in this project, for extra availability: Cloud Run then pulls from REGION-docker.pkg.dev/PROJECT/NAME-images/jobvm/controller@DIGEST, and the repository keeps a copy. Off: Cloud Run pulls the public image from ghcr.io directly. It needs a ghcr.io image (the default, or a controller_image on ghcr.io). The repository has a small storage cost."
  type        = bool
  default     = false
  validation {
    condition     = !var.controller_image_proxy || var.controller_image == "" || startswith(var.controller_image, "ghcr.io/")
    error_message = "controller_image_proxy needs a ghcr.io image: leave controller_image empty, or use a ghcr.io/... image."
  }
}

locals {
  # Launch placeholder: the public project of the runner image families.
  # Change it only here.
  release_project = "jobvm-public"

  # The primary source of the public controller image. The mirrors
  # docker.io/jobvm/controller and quay.io/jobvm/controller have the same
  # digest (scripts/release.sh).
  release_image_repo = "ghcr.io/jobvm/controller"

  # The runner image families of the release (the JobVM image build).
  release_runner_families = {
    x64   = "jobvm-runner-ubuntu-2404"
    arm64 = "jobvm-runner-ubuntu-2404-arm64"
  }

  # The release folder of jobvm_version: a GitHub release has the tag
  # vVERSION and flat asset names; a folder has VERSION/PATH.
  release_base = trimsuffix(var.release_base_url, "/")
  release_dir  = endswith(local.release_base, "/releases/download") ? "${local.release_base}/v${var.jobvm_version}" : "${local.release_base}/${var.jobvm_version}"

  # The controller image before the proxy: the variable, else the public
  # image of the module release, pinned by digest.
  controller_image_source = var.controller_image != "" ? var.controller_image : "${local.release_image_repo}@${var.controller_image_digest}"

  # With controller_image_proxy, the same path through the remote
  # repository: ghcr.io/X becomes REGION-docker.pkg.dev/PROJECT/NAME-images/X.
  # The reference reads the IAM member, so Cloud Run waits for the read
  # access of its service agent.
  controller_image = var.controller_image_proxy ? "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository_iam_member.controller_images_run[0].repository}/${trimprefix(local.controller_image_source, "ghcr.io/")}" : local.controller_image_source

  # The runner images: the variables, else the public family when the
  # release says that it has public images, else stock Ubuntu.
  release_images_public = length(data.http.release_runner_images) > 0 ? data.http.release_runner_images[0].status_code == 200 : false
  stock_ubuntu = {
    x64   = "projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-amd64"
    arm64 = "projects/ubuntu-os-cloud/global/images/family/ubuntu-2404-lts-arm64"
  }
  default_images = {
    for a, f in local.release_runner_families : a => local.release_images_public ? "projects/${local.release_project}/global/images/family/${f}" : local.stock_ubuntu[a]
  }
  image_x64   = var.image_x64 != "" ? var.image_x64 : local.default_images.x64
  image_arm64 = var.image_arm64 != "" ? var.image_arm64 : local.default_images.arm64
}

# controller_image_proxy: a remote repository (pull-through cache) of
# ghcr.io. The first pull of a digest copies the image into the
# repository. Later pulls work also when ghcr.io is down. The upstream is
# public, so the repository has no upstream credentials. The google
# provider also has remote_repository_config.docker_repository.custom_repository,
# but it is deprecated; common_repository is its replacement (as in
# registries.tf).
resource "google_artifact_registry_repository" "controller_images" {
  count         = var.controller_image_proxy ? 1 : 0
  project       = var.project_id
  location      = var.region
  repository_id = "${var.name}-images"
  description   = "JobVM controller image, pull-through cache of https://ghcr.io"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"
  labels        = { jobvm = "controller-images", jobvm-install = lower(var.name) }
  # CMEK (cmek.tf). A change replaces the repository.
  kms_key_name = local.kms_key != "" ? local.kms_key : null

  remote_repository_config {
    description = "ghcr.io (public JobVM controller image)"
    common_repository {
      uri = "https://ghcr.io"
    }
  }

  vulnerability_scanning_config {
    enablement_config = "DISABLED"
  }

  depends_on = [google_project_service.registries, google_kms_crypto_key_iam_member.agents]
}

# Cloud Run pulls the image with its service agent. The service agent of
# the project can read a repository of the same project, but the module
# grants the read access explicitly, so that a restricted project (an
# organization policy that removes default grants) works too.
resource "google_artifact_registry_repository_iam_member" "controller_images_run" {
  count      = var.controller_image_proxy ? 1 : 0
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.controller_images[0].repository_id
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:service-${data.google_project.this.number}@serverless-robot-prod.iam.gserviceaccount.com"
  depends_on = [google_project_service.apis]
}

# runner-images.json is in the release only when the image families of the
# release are public (scripts/release.sh --runner-images). An anonymous
# GET (a GitHub release asset answers with a redirect; the data source
# follows it): HTTP 200 means "use the public family". Any other status
# (404, 403 of a private dry-run bucket) means stock Ubuntu. The request
# has no credentials. It runs at plan time, and only when an image
# variable is empty.
data "http" "release_runner_images" {
  count = (var.image_x64 == "" || var.image_arm64 == "") && var.release_base_url != "" && var.jobvm_version != "dev" ? 1 : 0
  url   = "${local.release_dir}/runner-images.json"
}

# The bundle copy (release_base_url): the controller reads and creates the
# objects under jobvm-cache/, jobvm-otelcol/ and jobvm-ebpf/ (the gateway
# eBPF binary, gateway_ebpf.tf) only. It cannot delete or replace an
# object there (a fix of a security review): the copy needs get
# (objectViewer) and create with ifGenerationMatch=0 (objectCreator). The
# runner identities read only jobvm-cache/ and jobvm-otelcol/
# (bundles_condition).
resource "google_storage_bucket_iam_member" "controller_bundles" {
  count  = var.release_base_url != "" ? 1 : 0
  bucket = google_storage_bucket.artifacts.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title      = "jobvm-bundles-only"
    expression = local.controller_bundles_condition
  }
}

resource "google_storage_bucket_iam_member" "controller_bundles_create" {
  count  = var.release_base_url != "" ? 1 : 0
  bucket = google_storage_bucket.artifacts.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title      = "jobvm-bundles-only"
    expression = local.controller_bundles_condition
  }
}

locals {
  controller_bundles_condition = "${local.bundles_condition} || resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.artifacts.name}/objects/jobvm-ebpf/\")"
  bundles_condition            = "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.artifacts.name}/objects/jobvm-cache/\") || resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.artifacts.name}/objects/jobvm-otelcol/\")"
}
