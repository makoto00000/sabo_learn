#!/usr/bin/env bash
# Brings the tables of the database $1 up to date. Terraform runs this (main.tf): it has no resource for tables.
set -euo pipefail

[[ "$1" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "データベースのIDではない" >&2; exit 1; }
cd "$(dirname "$0")/../error-receiver"
config=$(mktemp ./wrangler.XXXXXX)
trap 'rm -f "$config" "$config.jsonc"' EXIT
sed "s/00000000-0000-0000-0000-000000000000/$1/" wrangler.jsonc > "$config.jsonc"
grep -q "$1" "$config.jsonc"
npx wrangler d1 migrations apply error-receiver --remote --config "$config.jsonc"
