#!/usr/bin/env bash
# Writes the plan to $1 and prints one line for each thing that would change. Terraform's own output goes to stderr.
# Fails if the database would be deleted, or replaced, which also deletes what is in it. Only -destroy may do that.
set -euo pipefail

terraform plan -input=false -out="$1" "${@:2}" 2>&1 | "$(dirname "$0")/hide_address.sh" >&2
changes=$(terraform show -json "$1" |
  jq -r '.resource_changes[]? | select(.change.actions != ["no-op"] and .change.actions != ["read"]) | "\(.change.actions | join("+")) \(.address)"')
if [[ " $* " != *" -destroy "* ]] && grep -q '^[a-z+]*delete[a-z+]* cloudflare_d1_database\.' <<< "$changes"; then
  echo "::error::データベースが消える変更なので、止めた。中のデータも消える" >&2
  exit 1
fi
echo "$changes"
