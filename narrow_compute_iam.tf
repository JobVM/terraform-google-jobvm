# Narrow Compute IAM of the controller (https://jobvm.dev/docs/security, "Narrow Compute
# IAM").
#
# Default (narrow_compute_iam = true since 2026-11-28): main.tf does not
# grant roles/compute.instanceAdmin.v1. This file makes two custom roles:
#
# - NAME_controller_compute: a project binding without a condition. It
#   has the permissions that IAM checks on the project, or on a resource
#   type that does not support resource.name conditions: the list calls
#   (also aggregatedList), the operations, the regions, zones and machine
#   types, the networks and subnets, the instance templates, and the read
#   and use permissions of images and snapshots. It has no permission
#   that changes a resource.
# - NAME_controller_compute_named: a conditional project binding. It has
#   the permissions that create, change or delete an instance, a disk, an
#   image or a snapshot. The condition allows only the resources whose
#   name starts with the install prefix "NAME-" (the job VM names, the
#   sticky disks with their images and warm-up disks, and the image
#   warm-up disks NAME-iwarm-*). The controller gives all these names.
#
# With narrow_compute_iam = false, the controller has
# roles/compute.instanceAdmin.v1 on the project (the behavior before
# 2026-11-28). It can then change each VM, disk, image and snapshot of
# the project.
#
# The person who applies needs iam.roles.create, iam.roles.update and
# iam.roles.delete (roles/iam.roleAdmin) for the custom roles.
#
# A deleted custom role stays in the project for 7 days. In that time the
# Google provider undeletes it on a new create, so a change of
# narrow_compute_iam from true to false and back within 7 days works.
# After 7 days, the role ID stays blocked for up to 30 more days, and a
# create with the same ID fails (provider docs of
# google_project_iam_custom_role).

variable "narrow_compute_iam" {
  description = "Narrow the Compute IAM of the controller (https://jobvm.dev/docs/security, \"Narrow Compute IAM\"). true: two custom roles in place of roles/compute.instanceAdmin.v1. The controller can create, change and delete only the instances, disks, images and snapshots whose name starts with NAME- (an IAM condition). It keeps the read and list permissions on the project. The person who applies needs roles/iam.roleAdmin. false: roles/compute.instanceAdmin.v1 on the project (the behavior before 2026-11-28)."
  type        = bool
  default     = true
}

locals {
  # The install ID (provider.InstallID): var.name without "-" at the end.
  compute_iam_prefix = "${replace(var.name, "/-+$/", "")}-"
  compute_role_base  = replace(var.name, "-", "_")

  # Checked on the project or on a resource type without resource.name
  # conditions. Read, list and use only.
  controller_compute_project_perms = [
    # List calls: IAM checks them on the project (parent-only
    # permissions). aggregatedList uses the list permission.
    "compute.instances.list",
    "compute.disks.list",
    "compute.images.list",
    "compute.snapshots.list",
    "compute.instanceTemplates.list",
    # Waits and polls of the zonal, regional and global operations, and
    # the aggregated list of the preemption operations.
    "compute.globalOperations.get",
    "compute.globalOperations.list",
    "compute.zoneOperations.get",
    "compute.zoneOperations.list",
    "compute.regionOperations.get",
    "compute.regionOperations.list",
    # The zones of a region (regional insert), quotas, machine and disk
    # types.
    "compute.regions.get",
    "compute.regions.list",
    "compute.zones.get",
    "compute.zones.list",
    "compute.machineTypes.get",
    "compute.machineTypes.list",
    "compute.diskTypes.get",
    "compute.diskTypes.list",
    "compute.acceleratorTypes.get",
    "compute.acceleratorTypes.list",
    "compute.projects.get",
    # The network of a new VM (the default network or the subnet of the
    # install, with or without an external IP).
    "compute.networks.get",
    "compute.networks.list",
    "compute.networks.use",
    "compute.networks.useExternalIp",
    "compute.subnetworks.get",
    "compute.subnetworks.list",
    "compute.subnetworks.use",
    "compute.subnetworks.useExternalIp",
    # Doctor checks of the console (gcp.firewall, gcp.egress, the managed
    # proxy and self NAT checks): read only.
    "compute.firewalls.get",
    "compute.firewalls.list",
    "compute.routes.get",
    "compute.routes.list",
    "compute.forwardingRules.get",
    "compute.regionBackendServices.get",
    # The runner images and the instance templates. The image names of a
    # catalog do not need the install prefix, so these permissions have
    # no condition.
    "compute.images.get",
    "compute.images.getFromFamily",
    "compute.images.useReadOnly",
    "compute.instanceTemplates.get",
    "compute.instanceTemplates.useReadOnly",
    # A sticky disk from a snapshot of an older controller.
    "compute.snapshots.get",
    "compute.snapshots.useReadOnly",
    # Doctor checks of the console (gcp.run-status and API checks).
    "resourcemanager.projects.get",
    "serviceusage.services.get",
    "serviceusage.services.list",
    "serviceusage.quotas.get",
  ]

  # Checked on the instance, disk, image or snapshot. The condition
  # allows only the names with the install prefix.
  controller_compute_named_perms = [
    "compute.instances.create",
    "compute.instances.delete",
    "compute.instances.get",
    "compute.instances.getGuestAttributes",
    "compute.instances.getSerialPortOutput",
    "compute.instances.setLabels",
    "compute.instances.setMetadata",
    "compute.instances.setTags",
    "compute.instances.setServiceAccount",
    "compute.instances.setScheduling",
    "compute.instances.setDiskAutoDelete",
    "compute.instances.updateShieldedInstanceConfig",
    "compute.instances.setShieldedInstanceIntegrityPolicy",
    "compute.instances.attachDisk",
    "compute.instances.detachDisk",
    "compute.instances.start",
    "compute.instances.stop",
    "compute.instances.suspend",
    "compute.instances.resume",
    "compute.instances.reset",
    "compute.disks.create",
    "compute.disks.delete",
    "compute.disks.get",
    "compute.disks.setLabels",
    "compute.disks.use",
    "compute.disks.useReadOnly",
    "compute.images.create",
    "compute.images.delete",
    "compute.images.setLabels",
    "compute.snapshots.delete",
  ]

  # The condition of the named role. resource.type keeps a name check to
  # its own resource type. The Project clause: IAM checks some create
  # calls on the project (for example, possibly regionInstances.bulkInsert).
  # The named role has no list permission, so the clause gives only
  # creates with a name of any form, not access to the resources of
  # others. extract("/instances/{name}") gives the part of the name after
  # "/instances/" (https://docs.cloud.google.com/iam/docs/configuring-resource-based-access).
  controller_compute_condition = join(" || ", concat(
    ["resource.type == \"cloudresourcemanager.googleapis.com/Project\""],
    [for t, seg in {
      Instance = "instances"
      Disk     = "disks"
      Image    = "images"
      Snapshot = "snapshots"
      } : format("(resource.type == \"compute.googleapis.com/%s\" && resource.name.extract(\"/%s/{name}\").startsWith(\"%s\"))",
    t, seg, local.compute_iam_prefix)],
  ))
}

resource "google_project_iam_custom_role" "controller_compute" {
  count       = var.narrow_compute_iam ? 1 : 0
  project     = var.project_id
  role_id     = "${local.compute_role_base}_controller_compute"
  title       = "JobVM controller Compute (${var.name}, project)"
  description = "Read, list and use permissions of the JobVM controller of install ${var.name}. No permission that changes a resource."
  permissions = local.controller_compute_project_perms
}

resource "google_project_iam_custom_role" "controller_compute_named" {
  count       = var.narrow_compute_iam ? 1 : 0
  project     = var.project_id
  role_id     = "${local.compute_role_base}_controller_compute_named"
  title       = "JobVM controller Compute (${var.name}, named)"
  description = "Create, change and delete permissions of the JobVM controller of install ${var.name}. The binding has a condition on the name prefix ${local.compute_iam_prefix}."
  permissions = local.controller_compute_named_perms
}

resource "google_project_iam_member" "controller_compute" {
  count   = var.narrow_compute_iam ? 1 : 0
  project = var.project_id
  role    = google_project_iam_custom_role.controller_compute[0].name
  member  = "serviceAccount:${google_service_account.controller.email}"
}

resource "google_project_iam_member" "controller_compute_named" {
  count   = var.narrow_compute_iam ? 1 : 0
  project = var.project_id
  role    = google_project_iam_custom_role.controller_compute_named[0].name
  member  = "serviceAccount:${google_service_account.controller.email}"
  condition {
    title       = "${var.name} resources"
    description = "Only the instances, disks, images and snapshots whose name starts with ${local.compute_iam_prefix}."
    expression  = local.controller_compute_condition
  }
}
