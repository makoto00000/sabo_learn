#!/usr/bin/env bash
# Prepares what Terraform needs in Cloudflare and GitHub, and has Terraform make or destroy the rest. See infra/README.md.
#
#   infra/setup.sh up      prepare, then run "terraform apply" in GitHub Actions (safe to run again)
#   infra/setup.sh down    run "terraform destroy" in GitHub Actions, then remove what up prepared
#
# Run it yourself, not through an AI: while it runs, it is logged in to Cloudflare. The login is kept in a temporary
# folder and ended when the script stops. The tokens go straight to GitHub and are never shown. The key for sending
# errors is only kept here, in infra/sender.env, because a backend needs it.
set -euo pipefail

REPO=makoto00000/sabo_learn
BUCKET=sabo-learn-tfstate       # infra/main.tf
WORKER=error-receiver           # infra/main.tf
READ_TOKEN=sabo-learn-plan
WRITE_TOKEN=sabo-learn-deploy
WORKFLOW=cloudflare_deploy.yml
SCOPES="account:read account_api_tokens:create d1.write workers-r2.write workers-r2-bucket-item.write workers-scripts.write"
SENDER_FILE=${SENDER_FILE:-$(dirname "$0")/sender.env}
API=${CLOUDFLARE_API_BASE_URL:-https://api.cloudflare.com/client/v4}

say() { echo "・$*"; }
stop() { echo "中止: $*" >&2; exit 1; }

cf() { XDG_CONFIG_HOME="$login" npx --yes cf@1.4.0 "$@"; }

log_in() {
  # A token in the environment would be used in place of the login.
  unset CLOUDFLARE_API_TOKEN CF_API_TOKEN CLOUDFLARE_API_KEY CF_API_KEY CLOUDFLARE_EMAIL CF_EMAIL CLOUDFLARE_AUTH_PROFILE
  export CLOUDFLARE_AUTH_USE_KEYRING=false
  login=$(mktemp -d)
  trap log_out EXIT
  trap 'exit 130' INT TERM
  say "Cloudflareにログインする。開いたブラウザで許可する"
  # shellcheck disable=SC2086
  cf auth login --scopes $SCOPES
  if [ -z "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
    CLOUDFLARE_ACCOUNT_ID=$(cf accounts list | jq -er 'if length == 1 then .[0].id else empty end') ||
      stop "Cloudflareのアカウントを1つに決められない。使うもののIDを、CLOUDFLARE_ACCOUNT_IDに入れて動かす"
  fi
  export CLOUDFLARE_ACCOUNT_ID
}

log_out() {
  [ -n "${login:-}" ] || return 0
  cf auth logout > /dev/null 2>&1 ||
    echo "Cloudflareからログアウトできなかった。ログイン情報はこのMacから消したが、Cloudflareの画面でcfの許可も取り消す" >&2
  rm -rf "$login"
  login=""
}

# Prints the ids of our tokens, by name.
token_ids() { cf accounts tokens list --per-page 50 | jq -r --arg name "$1" '.[] | select(.name == $name).id'; }

# Makes the token $1 with the permissions after it, and prints its value.
make_token() {
  local name=$1 groups policies; shift
  groups=$(cf accounts tokens permission-groups list | jq -ec '
    [.[] | select(.name as $n | $ARGS.positional | index($n)) | {id}] | select(length == ($ARGS.positional | length))' --args "$@") ||
    stop "トークンの権限（$*）が、Cloudflareの一覧に見つからない"
  policies=$(jq -nc --argjson groups "$groups" --arg account "com.cloudflare.api.account.$CLOUDFLARE_ACCOUNT_ID" \
    '[{effect: "allow", permission_groups: $groups, resources: {($account): "*"}}]')
  cf accounts tokens create --name "$name" --policies "$policies" \
    --expires-on "$(node -p 'new Date(Date.now() + 365 * 864e5).toISOString().slice(0, 19) + "Z"')" | jq -er .value
}

# Only develop can use the environment $1. $2 is the list of people who approve.
make_environment() {
  jq -n --argjson reviewers "$2" \
    '{reviewers: $reviewers, deployment_branch_policy: {protected_branches: false, custom_branch_policies: true}}' |
    gh api --method PUT "repos/$REPO/environments/$1" --input - > /dev/null
  local branches
  branches=$(gh api "repos/$REPO/environments/$1/deployment-branch-policies" --jq '.branch_policies[].name')
  if ! grep -qx develop <<< "$branches"; then
    gh api --method POST "repos/$REPO/environments/$1/deployment-branch-policies" -f name=develop > /dev/null
  fi
}

# Reads the value from stdin, so that it is not in the list of running programs.
set_secret() { gh secret set "$1" --repo "$REPO" "${@:2}" > /dev/null; }

no_deploy_running() {
  local running
  running=$(gh run list --repo "$REPO" --workflow "$WORKFLOW" --limit 20 --json status,url --jq '.[] | select(.status != "completed").url')
  [ -z "$running" ] || stop "終わっていないデプロイがある。承認するか取り消してから、もう一度動かす: $running"
}

# Has Terraform make everything, or destroy it with "-f destroy=true", and waits for it.
run_terraform() {
  local before run=""
  before=$(gh run list --repo "$REPO" --workflow "$WORKFLOW" --limit 1 --json databaseId --jq '.[0].databaseId // 0')
  gh workflow run "$WORKFLOW" --repo "$REPO" --ref develop "$@" > /dev/null
  for _ in $(seq 20); do
    run=$(gh run list --repo "$REPO" --workflow "$WORKFLOW" --event workflow_dispatch --limit 1 --json databaseId --jq ".[] | select(.databaseId > $before).databaseId")
    [ -z "$run" ] || break
    sleep "${WAIT:-3}"
  done
  [ -n "$run" ] || stop "Terraformの実行が始まらない。GitHubのActionsを確かめる"
  say "Terraformの実行を始めた。予定を見て承認する: https://github.com/$REPO/actions/runs/$run"
  gh run watch "$run" --repo "$REPO" --interval 10 --exit-status > /dev/null ||
    stop "Terraformの実行が終わらなかった。上のページで理由を確かめ、直したら、もう一度動かす"
}

sha256() { printf %s "$1" | openssl dgst -sha256 -r | cut -d' ' -f1; }

up() {
  no_deploy_running
  log_in

  local buckets
  buckets=$(cf r2 buckets list --name-contains "$BUCKET") ||
    stop "R2を使えない。Cloudflareの画面（Storage & databases → R2）で、利用の手続きを済ませる"
  if ! jq -e --arg name "$BUCKET" '.buckets | any(.name == $name)' <<< "$buckets" > /dev/null; then
    cf r2 buckets create --name "$BUCKET" --location-hint apac > /dev/null
  fi
  say "バケットを用意した"

  # Before the token that can make changes: without the reviewer, it could be used with no approval.
  make_environment cloudflare-plan '[]'
  make_environment cloudflare "$(gh api user --jq '[{type: "User", id: .id}]')"
  [ "$(gh api "repos/$REPO/environments/cloudflare" --jq '[.protection_rules[] | select(.type == "required_reviewers")] | length')" = 1 ] ||
    stop "GitHubのenvironmentに、承認する人を設定できなかった"
  say "GitHubに、承認の仕組みを用意した"

  local old read_token write_token ingest_key read_key subdomain
  old=$(tokens)
  read_token=$(make_token "$READ_TOKEN" "D1 Read" "Workers R2 Storage Read" "Workers Scripts Read")
  printf %s "$read_token" | set_secret CLOUDFLARE_READ_TOKEN --env cloudflare-plan
  write_token=$(make_token "$WRITE_TOKEN" "D1 Write" "Workers R2 Storage Write" "Workers Scripts Write")
  printf %s "$write_token" | set_secret CLOUDFLARE_API_TOKEN --env cloudflare
  for id in $old; do cf accounts tokens delete "$id" --force > /dev/null; done
  ingest_key=$(openssl rand -hex 32)
  read_key=$(openssl rand -hex 32)
  printf %s "$read_key" | set_secret ERROR_RECEIVER_READ_KEY
  gh variable set ERROR_RECEIVER_INGEST_KEY_SHA256 --repo "$REPO" --body "$(sha256 "$ingest_key")" > /dev/null
  gh variable set ERROR_RECEIVER_READ_KEY_SHA256 --repo "$REPO" --body "$(sha256 "$read_key")" > /dev/null
  printf %s "$CLOUDFLARE_ACCOUNT_ID" | set_secret CLOUDFLARE_ACCOUNT_ID
  say "トークンと鍵を作り、GitHubに登録した"

  subdomain=$(curl --silent --max-time 30 --retry 5 --retry-all-errors --fail --header @- \
    "$API/accounts/$CLOUDFLARE_ACCOUNT_ID/workers/subdomain" <<< "Authorization: Bearer $write_token" | jq -er '.result.subdomain | select(. != "")') ||
    stop "workers.devのサブドメインが分からない。Cloudflareの画面（Workers & Pages）を開いて決めてから、もう一度動かす"
  log_out
  local address="https://$WORKER.$subdomain.workers.dev/errors"
  rm -f "$SENDER_FILE"
  (umask 077; printf 'ERROR_RECEIVER_URL=%s\nERROR_RECEIVER_KEY=%s\n' "$address" "$ingest_key" > "$SENDER_FILE")

  gh variable set CLOUDFLARE_DEPLOY --repo "$REPO" --body true > /dev/null
  run_terraform

  printf %s "$address" | set_secret ERROR_RECEIVER_URL
  say "完了。保存したエラーが、1時間に1回issueになる"
}

# Removes what $1 lists, if there is any. The rest is the command that removes one of them.
remove_each() {
  local ids id
  ids=$($1) || return 1
  for id in $ids; do "${@:2}" "$id" > /dev/null || return 1; done
}

buckets() { cf r2 buckets list --name-contains "$BUCKET" | jq -r --arg name "$BUCKET" '.buckets[] | select(.name == $name).name'; }
objects() {
  local found
  found=$(buckets) || return 1
  [ -z "$found" ] || cf r2 objects list --bucket-name "$BUCKET" | jq -r '.[].key'
}
tokens() { token_ids "$READ_TOKEN" && token_ids "$WRITE_TOKEN"; }
environments() { gh api "repos/$REPO/environments" --jq '.environments[].name | select(. == "cloudflare" or . == "cloudflare-plan")'; }
variables() {
  gh variable list --repo "$REPO" --json name \
    --jq '.[].name | select(. == "CLOUDFLARE_DEPLOY" or . == "ERROR_RECEIVER_INGEST_KEY_SHA256" or . == "ERROR_RECEIVER_READ_KEY_SHA256")'
}
address_secret() { gh secret list --repo "$REPO" --json name --jq '.[].name | select(. == "ERROR_RECEIVER_URL")'; }
secrets() {
  gh secret list --repo "$REPO" --json name \
    --jq '.[].name | select(. == "ERROR_RECEIVER_READ_KEY" or . == "CLOUDFLARE_ACCOUNT_ID")'
}

delete_object() { cf r2 objects delete "$1" --bucket-name "$BUCKET" --force; }
delete_bucket() { cf r2 buckets delete "$1" --force; }
delete_token() { cf accounts tokens delete "$1" --force; }
delete_environment() { gh api --method DELETE "repos/$REPO/environments/$1"; }
delete_variable() { gh variable delete "$1" --repo "$REPO"; }
delete_secret() { gh secret delete "$1" --repo "$REPO"; }

down() {
  no_deploy_running
  echo "次のものを消す。保存したエラーやユーザーも消え、元に戻せない。"
  echo "  Terraformで作ったもの: Workerとデータベース"
  echo "  upで準備したもの: Cloudflareのバケット（$BUCKET）とトークン2つ、GitHub（$REPO）のenvironment 2つ、secrets、変数"
  local answer left=0
  read -r -p "消すなら delete と入力する: " answer || true
  [ "$answer" = delete ] || stop "何も消していない"

  # First, so that no error is read from a Worker that is gone.
  remove_each address_secret delete_secret || stop "GitHubのsecretsを消せなかった"
  # The variables are set last by up and removed only after this, so without them Terraform has nothing to destroy.
  local found
  found=$(variables)
  if grep -qx CLOUDFLARE_DEPLOY <<< "$found"; then
    run_terraform -f destroy=true
    say "Terraformで作ったものを消した"
  fi

  log_in
  local step
  for step in "GitHubの変数 variables delete_variable" "GitHubのsecrets secrets delete_secret" \
    "GitHubのenvironment environments delete_environment" "バケットの中身 objects delete_object" "バケット buckets delete_bucket" \
    "トークン tokens delete_token"; do
    # shellcheck disable=SC2086
    set -- $step
    if remove_each "$2" "$3"; then say "$1: 残っていない"; else echo "$1: 消せなかった" >&2; left=1; fi
  done
  rm -f "$SENDER_FILE"
  [ "$left" = 0 ] || stop "消せなかったものがある。もう一度動かすか、画面から消す"
  say "完了。CloudflareのアカウントとR2の契約は残っている"
}

for tool in gh jq node npx openssl curl; do command -v "$tool" > /dev/null || stop "$tool が要る"; done
GH_TOKEN=$(gh auth token --user "${REPO%%/*}") || stop "gh auth login で、${REPO%%/*} としてログインする"
export GH_TOKEN
case "${1:-}" in
  up) up ;;
  down) down ;;
  *) stop "infra/setup.sh up か infra/setup.sh down で動かす" ;;
esac
