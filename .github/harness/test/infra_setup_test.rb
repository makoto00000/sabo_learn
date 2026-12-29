# 2026-12-24: infra/setup.sh is logged in to Cloudflare while it runs, and hands the tokens to GitHub.
# Every outside command is replaced with a fake that records how it was called.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"

# The messages are in Japanese, also where the locale is not set.
Encoding.default_external = Encoding::UTF_8

class InfraSetupTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)

  FAKES = {
    # called as: npx --yes cf@VERSION ...
    "npx" => <<~'SH',
      shift 2
      echo "cf $*" >> "$LOG"
      case "$*" in
        "accounts list") echo '[{"id":"acc"}]' ;;
        "r2 buckets list"*) [ -z "$NO_R2" ] || exit 1; echo '{"buckets":[{"name":"sabo-learn-tfstate"},{"name":"sabo-learn-tfstate-2"}]}' ;;
        "r2 objects list"*) echo '[{"key":"terraform.tfstate"}]' ;;
        "accounts tokens permission-groups list") echo '[{"id":"1","name":"D1 Read"},{"id":"2","name":"D1 Write"},{"id":"3","name":"Workers R2 Storage Read"},{"id":"4","name":"Workers R2 Storage Write"},{"id":"5","name":"Workers Scripts Write"},{"id":"6","name":"Workers Scripts Read"}]' ;;
        "accounts tokens list"*) echo '[{"id":"old","name":"sabo-learn-plan"},{"id":"other","name":"other"}]' ;;
        "accounts tokens create"*) echo '{"value":"cfat_SECRET"}' ;;
        "r2 objects delete"*) [ -z "$STATE_STAYS" ] || exit 1 ;;
      esac
    SH
    "gh" => <<~'SH',
      echo "gh $*" >> "$LOG"
      case "$*" in
        "auth token"*) echo token ;;
        *"--method POST"*deployment-branch-policies*) exit "${LIMIT_FAILS:-0}" ;;
        *deployment-branch-policies*) echo "${BRANCHES-develop}" ;;
        "api repos/makoto00000/sabo_learn/environments --jq"*) printf 'cloudflare\ncloudflare-plan\n' ;;
        "variable list"*) [ -n "$NEVER_DEPLOYED" ] || echo CLOUDFLARE_DEPLOY ;;
        "secret list"*ERROR_RECEIVER_URL*) echo ERROR_RECEIVER_URL ;;
        "secret list"*) echo ERROR_RECEIVER_READ_KEY ;;
        "run watch"*) exit "${RUN_FAILS:-0}" ;;
        "run list"*status,url*) echo "$RUNNING" ;;
        "run list"*workflow_dispatch*) echo 8 ;;
        "run list"*) echo 7 ;;
        "secret set"*|*"--input -") cat > /dev/null ;;
      esac
    SH
    "curl" => "cat > /dev/null; echo '{\"result\":{\"subdomain\":\"sub\"}}'",
    "node" => "echo 2027-01-01T00:00:00Z",
    "openssl" => %(if [ "$1" = rand ]; then echo KEY_SECRET; else cat > /dev/null; echo "hash *stdin"; fi)
  }.freeze

  def run_setup(command, input: "", env: {})
    Dir.mktmpdir do |dir|
      FAKES.each { |name, body| File.write("#{dir}/#{name}", "#!/usr/bin/env bash\n#{body}\n", perm: 0o755) }
      log = "#{dir}/log"
      output, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV["PATH"]}", "LOG" => log, "WAIT" => "0", "TMPDIR" => dir }.merge(env),
                                       "bash", "#{ROOT}/infra/setup.sh", command, stdin_data: input)
      # The login is in a folder that mktemp made here.
      assert_empty Dir["#{dir}/tmp.*"], "the login is still there"
      [status.success?, output, File.exist?(log) ? File.readlines(log, chomp: true) : []]
    end
  end

  def position(calls, text) = calls.index { |c| c.include?(text) } || flunk("not called: #{text}\n#{calls.join("\n")}")

  def test_up_never_shows_a_token_or_a_key
    ok, output, calls = run_setup("up")
    assert ok, output
    refute_match(/cfat_SECRET|KEY_SECRET/, output + calls.join("\n"))
  end

  def test_up_makes_the_environment_before_the_token_and_the_switch_last
    _, _, calls = run_setup("up")
    environment = position(calls, "--method PUT repos/makoto00000/sabo_learn/environments/cloudflare --input")
    token = position(calls, "secret set CLOUDFLARE_API_TOKEN")
    switch = position(calls, "variable set CLOUDFLARE_DEPLOY")
    assert_operator environment, :<, token
    assert_operator token, :<, switch
    assert_operator position(calls, "cf auth logout"), :<, switch
    assert_equal ["cf accounts tokens delete old --force"], calls.grep(/tokens delete/).uniq
  end

  def test_up_registers_everything_that_the_workflow_reads
    _, _, calls = run_setup("up")
    workflow = File.read("#{ROOT}/.github/workflows/cloudflare_deploy.yml")
    %w[secret var].each do |kind|
      # Only a person knows the id of the app at Google.
      used = workflow.scan(/\b#{kind}s\.(\w+)/).flatten.uniq - ["GOOGLE_CLIENT_ID"]
      refute_empty used
      assert_empty used - calls.filter_map { |c| c[/#{kind}(?:iable)? set (\w+)/, 1] }
    end
  end

  # Without the limit, a workflow in any branch could read the tokens.
  def test_up_lets_only_develop_use_the_tokens
    ok, output, calls = run_setup("up", env: { "BRANCHES" => "" })
    assert ok, output
    %w[cloudflare-plan cloudflare].each do |name|
      limited = position(calls, "--method POST repos/makoto00000/sabo_learn/environments/#{name}/deployment-branch-policies -f name=develop")
      assert_operator limited, :<, position(calls, "tokens create")
    end
  end

  def test_up_stops_when_the_tokens_cannot_be_limited
    ok, _, calls = run_setup("up", env: { "BRANCHES" => "", "LIMIT_FAILS" => "1" })
    refute ok
    assert_empty calls.grep(/tokens create|secret set|variable set/)
    assert_includes calls, "cf auth logout"
  end

  def test_up_logs_out_when_r2_cannot_be_used
    ok, output, calls = run_setup("up", env: { "NO_R2" => "1" })
    refute ok
    assert_includes output, "利用の手続き"
    assert_equal "cf auth logout", calls.last
  end

  def test_down_removes_only_what_belongs_to_this_project
    ok, output, calls = run_setup("down", input: "delete\n")
    assert ok, output
    assert_equal ["cf accounts tokens delete old --force", "cf r2 buckets delete sabo-learn-tfstate --force",
                  "cf r2 objects delete terraform.tfstate --bucket-name sabo-learn-tfstate --force"],
                 calls.grep(/^cf .* delete /).sort
    assert_equal 2, calls.grep(/--method DELETE/).size
    assert_equal "cf auth logout", calls.last
  end

  # The state says what Terraform made. Without it, or without the token, nothing could be destroyed any more.
  def test_down_has_terraform_destroy_before_removing_what_it_needs
    _, _, calls = run_setup("down", input: "delete\n")
    destroyed = position(calls, "run watch")
    assert_operator position(calls, "-f destroy=true"), :<, destroyed
    ["variable delete", "--method DELETE", "secret delete ERROR_RECEIVER_READ_KEY", "r2 objects delete", "tokens delete"].each do |removal|
      assert_operator destroyed, :<, position(calls, removal), removal
    end
  end

  def test_down_keeps_everything_when_destroying_fails
    ok, _, calls = run_setup("down", input: "delete\n", env: { "RUN_FAILS" => "1" })
    refute ok
    assert_equal ["gh secret delete ERROR_RECEIVER_URL --repo makoto00000/sabo_learn"], calls.grep(/ delete |DELETE/)
  end

  def test_down_does_not_start_terraform_when_it_never_ran
    ok, output, calls = run_setup("down", input: "delete\n", env: { "NEVER_DEPLOYED" => "1" })
    assert ok, output
    assert_empty calls.grep(/workflow run/)
    position(calls, "cf r2 buckets delete")
  end

  def test_down_does_nothing_without_the_word
    ["", "y\n"].each do |input|
      ok, _, calls = run_setup("down", input: input)
      refute ok
      assert_empty calls.grep(/^cf|delete/i)
    end
  end

  def test_down_goes_on_and_reports_when_something_stays
    ok, output, calls = run_setup("down", input: "delete\n", env: { "STATE_STAYS" => "1" })
    refute ok
    assert_includes output, "バケットの中身: 消せなかった"
    position(calls, "cf accounts tokens delete")
  end

  def test_neither_starts_during_a_deploy
    %w[up down].each do |command|
      ok, _, calls = run_setup(command, input: "delete\n", env: { "RUNNING" => "https://example.com/run" })
      refute ok
      assert_empty calls.grep(/^cf/)
    end
  end

  # 2026-12-28: `down` stopped at "$BUCKET（" on macOS (#196). Its bash 3.2 reads the bracket as part of the name,
  # and the bash of the CI does not, so this looks at the text.
  def test_a_variable_before_a_japanese_character_has_braces
    root = File.expand_path("../../..", __dir__)
    bad = Dir[File.join(root, "{infra,.github/harness}/**/*.sh")].flat_map do |f|
      File.readlines(f, encoding: "UTF-8").each_with_index.filter_map { |l, i| "#{f.delete_prefix("#{root}/")}:#{i + 1}" if l.match?(/\$\w+[^\x00-\x7F]/) }
    end
    assert_empty bad
  end
end
