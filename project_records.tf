# Records of the customer project.
#
# Each hour the janitor reads the free Cloud Monitoring metrics of the
# install: the packets that Cloud NAT dropped because a VM had no free NAT
# port, the NAT port use, and the boot disk peaks against the provisioned
# limits. Once a day it reads the role recommendations of the IAM
# recommender for the runner service accounts. The events project.nat,
# job.project_records and project.iam go to the insights view nat_facts and
# to the optimizer rules nat_ports, disk_limit and unused_role.
#
# IAM (main.tf grants them with project_records): roles/monitoring.viewer
# (monitoring.timeSeries.list) and roles/recommender.iamViewer
# (recommender.iamPolicyRecommendations.list). The API
# recommender.googleapis.com is turned on.
#
# The paid Google logs (Data Access audit logs, Cloud DNS query logs, VPC
# Flow Logs) stay off. The doctor check gcp.paid-logs names their cost.
variable "project_records" {
  description = "Read Cloud NAT drops and boot-disk peaks (hourly), and runner IAM advice (daily). Writes project.nat, job.project_records, project.iam (nat_facts; nat_ports/disk_limit/unused_role). Grants monitoring.viewer, recommender.iamViewer; enables Recommender API. Errors change nothing."
  type        = bool
  default     = true
}
