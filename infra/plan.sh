#!/usr/bin/env bash
# Writes the plan to $1 and prints one line for each thing that would change. Terraform's own output goes to stderr.
set -euo pipefail

terraform plan -input=false -out="$1" "${@:2}" >&2
terraform show -json "$1" |
  jq -r '.resource_changes[]? | select(.change.actions != ["no-op"] and .change.actions != ["read"]) | "\(.change.actions | join("+")) \(.address)"'
