#!/usr/bin/env bash
# Gives Terraform access to its state file in R2, from the Cloudflare token alone: the key's id is the token's id,
# and the secret is the SHA-256 of the token (https://developers.cloudflare.com/r2/api/tokens/).
set -euo pipefail

: "${CLOUDFLARE_API_TOKEN:?}" "${CLOUDFLARE_ACCOUNT_ID:?}" "${GITHUB_ENV:?}"
api="https://api.cloudflare.com/client/v4/accounts/$CLOUDFLARE_ACCOUNT_ID/tokens/verify"
id=$(curl --silent --max-time 30 --retry 2 --header @- "$api" <<< "Authorization: Bearer $CLOUDFLARE_API_TOKEN" |
  jq -er 'select(.result.status == "active").result.id') ||
  { echo "::error::Cloudflareのトークンが使えない。アカウントのトークンか、期限が切れていないかを確かめる"; exit 1; }
secret=$(printf %s "$CLOUDFLARE_API_TOKEN" | openssl dgst -sha256 -r | cut -d' ' -f1)
echo "::add-mask::$id"
echo "::add-mask::$secret"
{
  echo "AWS_ACCESS_KEY_ID=$id"
  echo "AWS_SECRET_ACCESS_KEY=$secret"
  echo "AWS_ENDPOINT_URL_S3=https://$CLOUDFLARE_ACCOUNT_ID.r2.cloudflarestorage.com"
} >> "$GITHUB_ENV"
