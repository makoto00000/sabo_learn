#!/usr/bin/env bash
# Brings the tables of the database $3 up to date. Terraform runs this: it has no resource for tables.
# $1 is the folder with migrations/, and $2 the name of the database in its wrangler.jsonc.
set -euo pipefail

[[ "$3" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "データベースのIDではない" >&2; exit 1; }
cd "$(dirname "$0")/../$1"
config=$(mktemp ./wrangler.XXXXXX)
trap 'rm -f "$config" "$config.jsonc"' EXIT
sed "s/00000000-0000-0000-0000-000000000000/$3/" wrangler.jsonc > "$config.jsonc"
grep -q "$3" "$config.jsonc"
npx wrangler d1 migrations apply "$2" --remote --config "$config.jsonc"
