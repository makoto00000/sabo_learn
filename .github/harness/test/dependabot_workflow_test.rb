# Guards the safety properties of the stage-1 workflow so a later edit cannot quietly undo them.
require "minitest/autorun"
require "yaml"
require "json"
require "open3"
require "tmpdir"

class DependabotWorkflowTest < Minitest::Test
  PATH = File.expand_path("../../workflows/dependabot_pr_comment.yml", __dir__)

  def setup
    @wf = YAML.safe_load(File.read(PATH), aliases: false)
    @job = @wf.fetch("jobs").fetch("comment")
    @claude = @job.fetch("steps").find { |s| s["id"] == "claude" }
  end

  def claude_args = @claude.fetch("with").fetch("claude_args")

  def test_no_bare_read_or_grep_allow_rule
    refute_match(/--allowedTools[^-]*\b(Read|Grep)\b/, claude_args)
  end

  def test_write_shell_and_network_tools_are_denied
    denied = claude_args[/--disallowedTools\s+"([^"]+)"/, 1].to_s.split(",")
    %w[Bash Edit Write NotebookEdit WebFetch WebSearch].each { |t| assert_includes denied, t }
  end

  def test_reads_outside_workspace_are_blocked
    settings = JSON.parse(@claude.fetch("with").fetch("settings"))
    assert_equal true, settings.dig("permissions", "blockReadsOutsideWorkingDirectories")
    assert_includes settings.dig("permissions", "deny"), "Read(//proc/**)"
  end

  def test_gh_token_not_exposed_to_claude_step
    refute (@job["env"] || {}).key?("GH_TOKEN")
    refute (@claude["env"] || {}).key?("GH_TOKEN")
  end

  def test_checkout_does_not_persist_credentials
    checkout = @job.fetch("steps").find { |s| s["uses"].to_s.start_with?("actions/checkout") }
    assert_equal false, checkout.fetch("with", {})["persist-credentials"]
  end

  def test_claude_step_times_out_before_the_job
    assert @claude["timeout-minutes"], "claude step needs its own timeout"
    assert_operator @claude["timeout-minutes"], :<, @job.fetch("timeout-minutes")
  end

  def test_concurrency_group_is_per_actor
    assert_includes @wf.fetch("concurrency").fetch("group"), "github.actor"
  end

  # 2026-12-18: grouped PRs (#131: 11 updates, #128: 8) ended after 16 turns with --max-turns 15.
  def test_max_turns_leaves_room_for_grouped_prs
    assert_operator claude_args[/--max-turns\s+(\d+)/, 1].to_i, :>=, 30
  end

  # 2026-12-18: skip Claude when the same updates already have a successful comment.
  def step_index(&blk) = @job.fetch("steps").index(&blk)

  def test_skip_check_runs_before_claude
    check = step_index { |s| s["id"] == "check" }
    assert check, "needs a step with id: check"
    assert_operator check, :<, step_index { |s| s["id"] == "claude" }
  end

  def test_claude_render_and_post_are_skipped_when_already_investigated
    names = ["Investigate with Claude", "Render comment", "Create or update the comment"]
    names.each do |n|
      step = @job.fetch("steps").find { |s| s["name"] == n }
      assert_includes step.fetch("if", ""), "steps.check.outputs.skip", n
    end
  end

  def test_pr_comments_are_kept_out_of_the_workspace_claude_reads
    run = @job.fetch("steps").find { |s| s["id"] == "check" }.fetch("run")
    assert_includes run, "$RUNNER_TEMP/comments.json"
  end

  # 2026-12-18: release notes and the CI list are gathered by the workflow, not by Claude.
  def test_context_step_runs_before_claude_and_only_when_needed
    ctx = step_index { |s| s["id"] == "context" }
    assert ctx, "needs a step with id: context"
    assert_operator ctx, :<, step_index { |s| s["id"] == "claude" }
    assert_includes @job.fetch("steps")[ctx].fetch("if", ""), "steps.check.outputs.skip"
  end

  def test_key_is_salted_with_the_prompt_and_schema
    run = @job.fetch("steps").find { |s| s["id"] == "check" }.fetch("run")
    assert_includes run, "dependabot_pr_comment.prompt.md"
    assert_includes run, "dependabot_pr_comment.schema.json"
  end

  # 2026-12-21: Dependabot ignored `@dependabot recreate` on #125 and #129, so the harness could
  # not be tried again there. People with write access can now run stage 1 on a PR by number.
  def triggers = @wf["on"] || @wf[true]

  def step_named(name) = @job.fetch("steps").find { |s| s["name"] == name }

  def test_manual_run_takes_a_required_pr_number
    input = triggers.fetch("workflow_dispatch").fetch("inputs").fetch("pr_number")
    assert_equal true, input["required"]
  end

  def test_automatic_runs_still_need_dependabot_as_author_and_actor
    cond = @job.fetch("if")
    assert_includes cond, "github.event_name == 'workflow_dispatch'"
    assert_includes cond, "github.event.pull_request.user.login == 'dependabot[bot]' && github.actor == 'dependabot[bot]'"
  end

  # The harness scripts run next to the Claude token, so the PR is vetted before its code is checked out.
  def test_manual_run_vets_the_pr_before_checkout
    guard = step_index { |s| s["id"] == "guard" }
    assert guard, "needs a step with id: guard"
    assert_operator guard, :<, step_index { |s| s["uses"].to_s.start_with?("actions/checkout") }
    assert_equal "github.event_name == 'workflow_dispatch'", @job.fetch("steps")[guard]["if"]
  end

  def run_guard(pr_number, api_reply)
    script = @job.fetch("steps").find { |s| s["id"] == "guard" }.fetch("run")
    Dir.mktmpdir do |dir|
      gh = File.join(dir, "gh")
      File.write(gh, "#!/bin/sh\nprintf '%s\\n' \"$GH_REPLY\"\n")
      File.chmod(0o755, gh)
      env = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "GH_REPLY" => api_reply,
              "REPO" => "o/r", "PR_NUMBER" => pr_number }
      Open3.capture2e(env, "bash", "-e", "-c", script)[1].success?
    end
  end

  def test_guard_accepts_an_open_dependabot_pr
    assert run_guard("129", "dependabot[bot] o/r open develop")
  end

  def test_guard_refuses_everything_else
    refute run_guard("1", "someone o/r open develop"), "another author"
    refute run_guard("1", "dependabot[bot] fork/r open develop"), "a fork"
    refute run_guard("1", "dependabot[bot] o/r closed develop"), "a closed PR"
    refute run_guard("1", "dependabot[bot] o/r open main"), "another base branch"
    refute run_guard("1/merge", "dependabot[bot] o/r open develop"), "not a number"
    refute run_guard("", "dependabot[bot] o/r open develop"), "empty"
    refute run_guard("1\nx", "dependabot[bot] o/r open develop"), "more than one line"
  end

  def test_manual_run_checks_out_the_pr_with_the_harness_of_the_chosen_branch
    checkout = @job.fetch("steps").find { |s| s["uses"].to_s.start_with?("actions/checkout") }
    assert_includes checkout.dig("with", "ref").to_s, "refs/pull/"
    harness = step_named("Use the harness from the chosen branch")
    assert_equal "github.event_name == 'workflow_dispatch'", harness["if"]
    assert_includes harness.fetch("run"), 'git checkout "$GITHUB_SHA" -- .github/harness'
  end

  def test_manual_run_never_skips
    run = @job.fetch("steps").find { |s| s["id"] == "check" }.fetch("run")
    assert_match(/if \[ "\$GITHUB_EVENT_NAME" != "workflow_dispatch" \] && .*"\$old" = "\$key"/, run)
  end

  def test_pr_number_comes_from_either_trigger
    expr = "github.event.pull_request.number || inputs.pr_number"
    assert_includes @job.fetch("env").fetch("PR_NUMBER"), expr
    assert_includes @wf.fetch("concurrency").fetch("group"), expr
  end

  # 2026-12-21: Claude gets the CI results, so the job waits for CI before calling it.
  def test_ci_step_runs_before_claude_and_only_when_needed
    ci = step_index { |s| s["id"] == "ci" }
    assert ci, "needs a step with id: ci"
    assert_operator ci, :<, step_index { |s| s["id"] == "claude" }
    assert_includes @job.fetch("steps")[ci].fetch("if", ""), "steps.check.outputs.skip"
  end

  def test_job_outlasts_waiting_for_ci_plus_claude
    ci = @job.fetch("steps").find { |s| s["id"] == "ci" }
    assert_operator ci.fetch("env").fetch("CI_WAIT_SECONDS").to_i, :<, ci.fetch("timeout-minutes") * 60
    assert_operator ci.fetch("timeout-minutes") + @claude.fetch("timeout-minutes"), :<, @job.fetch("timeout-minutes")
  end

  def test_token_can_read_actions_but_write_only_to_the_pr
    assert_equal({ "contents" => "read", "actions" => "read", "pull-requests" => "write" }, @wf.fetch("permissions"))
  end

  def test_schema_asks_for_the_cause_of_each_ci_failure
    schema = JSON.parse(File.read(File.expand_path("../dependabot_pr_comment.schema.json", __dir__)))
    assert_includes schema.fetch("required"), "ci_failures"
    assert_equal %w[cause ci], schema.dig("properties", "ci_failures", "items", "required").sort
  end

  def schema = JSON.parse(File.read(File.expand_path("../dependabot_pr_comment.schema.json", __dir__)))

  # 2026-12-21: one list for people mixed decisions with work CI had done (#129). Each kind has its own fields.
  def test_schema_separates_decisions_screen_checks_and_unverified
    props = schema.fetch("properties")
    refute_includes props, "manual_checks"
    assert_empty %w[decisions screen_checks unverified] - schema.fetch("required")
    assert_equal %w[options question], props.dig("decisions", "items", "required").sort
    assert_equal 2, props.dig("decisions", "items", "properties", "options", "minItems")
    assert_equal %w[action expected where], props.dig("screen_checks", "items", "required").sort
    assert_equal "string", props.dig("unverified", "items", "type")
  end

  # 2026-12-18: comments listed up to 8 checks for people; keep them short enough to read.
  def test_schema_caps_what_people_have_to_read
    caps = %w[decisions screen_checks unverified].map { |k| schema.dig("properties", k, "maxItems") }
    assert_equal [3, 5, 5], caps
  end

  # 2026-12-21: version ranges and the risk of a major update are computed, not left to Claude.
  def test_node_ranges_are_judged_before_claude_and_reach_the_comment
    ctx = @job.fetch("steps").find { |s| s["id"] == "context" }.fetch("run")
    assert_includes ctx, "node_engines.rb"
    assert_includes step_named("Render comment").fetch("run"), '"$KEY" .pr-context'
  end

  def test_schema_asks_whether_each_updated_package_is_used
    assert_includes schema.fetch("required"), "dependencies"
    item = schema.dig("properties", "dependencies", "items")
    assert_equal %w[evidence name used], item.fetch("required").sort
    assert_equal "boolean", item.dig("properties", "used", "type")
  end

  # 2026-12-21: the workflow only reports whether a PR would qualify. It must not be able to merge.
  def test_release_dates_are_collected_for_the_automerge_verdict
    assert_includes @job.fetch("steps").find { |s| s["id"] == "context" }.fetch("run"), "automerge.rb"
  end

  def test_the_workflow_cannot_merge
    refute_match(/gh pr merge|enablePullRequestAutoMerge|pulls\/[^ ]*\/merge"?( |$)/, @job.fetch("steps").map { |s| s["run"] }.compact.join("\n"))
    assert_equal "read", @wf.fetch("permissions").fetch("contents")
  end

  def test_claude_is_not_told_about_the_automerge_verdict
    refute_match(/自動マージ|automerge/, File.read(File.expand_path("../dependabot_pr_comment.prompt.md", __dir__)))
  end
end
