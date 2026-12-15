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
  description = "Read the records of this project that a hosted runner product cannot read. Each hour, the controller reads the free Cloud Monitoring metrics of Cloud NAT and of the boot disks. For Cloud NAT, these are the packets that NAT dropped because it had no free port. For the boot disks, these are the peaks against the provisioned limits. Each day, the controller reads the role recommendations of the IAM recommender for the runner service accounts. Events: project.nat, job.project_records and project.iam. Insights view: nat_facts. Optimizer rules: nat_ports, disk_limit and unused_role. Terraform grants roles/monitoring.viewer and roles/recommender.iamViewer to the controller and turns on recommender.googleapis.com. An error changes nothing."
  type        = bool
  default     = true
}
