#!/bin/bash
# Writes job_facts.schema.json and step_facts.schema.json: the columns of
# the queries job_facts.sql and step_facts.sql, in their order. Terraform
# makes the tables job_facts_table and step_facts_table with these columns
# (insights.tf, insights_tables). Run it after a change of the columns of
# a query.
#
# It needs an install with insights (the views events and cost_lines must
# have the new columns: apply with insights_tables = false first when a
# change adds a column to them), tofu or terraform, curl, jq and gcloud.
# It sends BigQuery dry runs only: no data is read, nothing is billed.
#
# Usage: terraform/insights/schema.sh PROJECT INSTALL_NAME [LOCATION]
set -euo pipefail
project=${1:?project}
name=${2:?install name}
location=${3:-}
dir=$(cd "$(dirname "$0")" && pwd)
dataset="$project.${name//-/_}_insights"
tf=$(command -v tofu || command -v terraform)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT

# Render the two queries as the view job_facts does with insights_tables
# = false (the same columns as the other renders).
cat >"$work/main.tf" <<EOF
locals {
  vars = {
    logs      = "$project.${name//-/_}_insights_logs._AllLogs"
    dataset   = "$dataset"
    install   = "$name"
    job_cost  = ""
    cost_days = 400
    ts_from   = "TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 DAY)"
    ts_to     = "CURRENT_TIMESTAMP()"
    day_from  = "DATE '1970-01-01'"
    day_to    = "DATE '9999-12-31'"
  }
  jf = templatefile("$dir/job_facts.sql", local.vars)
}
output "job_facts" { value = local.jf }
output "step_facts" { value = templatefile("$dir/step_facts.sql", merge(local.vars, { jf = "(\n\${local.jf}\n)" })) }
EOF
(cd "$work" && "$tf" init -input=false >/dev/null && "$tf" apply -auto-approve -input=false >/dev/null)
token=$(gcloud auth print-access-token)
for q in job_facts step_facts; do
  (cd "$work" && "$tf" output -raw "$q") >"$work/$q.sql"
  jq -n --rawfile sql "$work/$q.sql" --arg loc "$location" \
    '{query: $sql, useLegacySql: false, dryRun: true} + (if $loc == "" then {} else {location: $loc} end)' |
    curl -sS --fail-with-body -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
      -d @- "https://bigquery.googleapis.com/bigquery/v2/projects/$project/queries" |
    jq '[.schema.fields[] | {name, type, mode: (.mode // "NULLABLE")}]' >"$dir/$q.schema.json"
  echo "$dir/$q.schema.json: $(jq length "$dir/$q.schema.json") columns"
done
