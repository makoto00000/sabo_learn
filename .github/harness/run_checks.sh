# Sourced by issue_attempt.yml: runs every check on a change and keeps the logs of those that fail,
# so the next attempt sees all failures at once.
#   source run_checks.sh PATCH DIR; check NAME COMMAND...; check_tests_fail_before_the_fix COMMAND...; finish
# KIND is the kind of the plan. ERROR is the error of the issue as JSON, or null.
set -uo pipefail
harness=$(mktemp -d)
cp -R .github/harness/. "$harness"
patch=$1
dir=$2
report="$RUNNER_TEMP/${dir//\//-}.md"
output=$GITHUB_OUTPUT
root=$PWD
failed=""
: > "$report"
git apply --index "$patch" || exit 1
tests=$(ruby "$harness/issue_change.rb" tests "$dir") || exit 1

# The checked code must not be able to write this job's outputs.
quietly() { (cd "$root/$dir" && env -u GITHUB_OUTPUT -u GITHUB_ENV -u GITHUB_PATH -u GITHUB_STEP_SUMMARY "$@") > "$RUNNER_TEMP/check.log" 2>&1; }

fail() {
  failed="$failed $1"
  { printf '# %s に落ちた\n\n%s\n\n```\n' "$1" "$2"; tail -n 200 "$RUNNER_TEMP/check.log"; printf '```\n\n'; } >> "$report"
}

check() {
  local name=$1; shift
  echo "::group::$name"
  if quietly "$@"; then echo "$name: ok"; else fail "$name" "実行したもの: $*"; echo "$name: failed"; fi
  cat "$RUNNER_TEMP/check.log"
  echo "::endgroup::"
}

# A test that already passes without the fix says nothing about the fix.
check_tests_fail_before_the_fix() {
  if [ "$KIND" != "不具合の修正" ] || [ -z "$tests" ]; then return; fi
  local files=()
  while IFS= read -r file; do files+=("$file"); done <<< "$tests"
  git -C "$root" stash push --quiet --staged || exit 1
  (cd "$root/$dir" && git checkout --quiet 'stash@{0}' -- "${files[@]}") || exit 1
  if quietly "$@" "${files[@]}"; then fail "直す前のコードでの失敗" "足したテストが、直す前のコードでも通る。不具合を捉えるテストにする。"
  elif [ "${ERROR:-null}" != null ] && ! ruby "$harness/issue_change.rb" reproduced "$ERROR" "$RUNNER_TEMP/check.log"; then
    fail "issueと同じエラーの再現" "足したテストは、直す前のコードで落ちるが、issueと同じエラーは起きていない。起こすエラー: $ERROR"
  fi
  echo "before the fix:"; cat "$RUNNER_TEMP/check.log"
  git -C "$root" reset --hard --quiet && git -C "$root" stash pop --quiet --index
}

finish() { echo "failed=$(echo "$failed" | xargs)" | tee -a "$output"; }
