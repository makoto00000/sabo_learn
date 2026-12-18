# Guards the safety properties of the stage-1 workflow so a later edit cannot quietly undo them.
require "minitest/autorun"
require "yaml"
require "json"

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

  # 2026-12-18: comments listed up to 8 manual checks; keep them short enough to read.
  def test_schema_caps_manual_checks_at_five
    schema = JSON.parse(File.read(File.expand_path("../dependabot_pr_comment.schema.json", __dir__)))
    assert_equal 5, schema.dig("properties", "manual_checks", "maxItems")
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

  def test_schema_separates_unverified_from_manual_checks
    schema = JSON.parse(File.read(File.expand_path("../dependabot_pr_comment.schema.json", __dir__)))
    assert_includes schema.fetch("required"), "unverified"
    assert_equal 5, schema.dig("properties", "unverified", "maxItems")
  end

  def test_check_items_say_whether_ci_can_tell
    schema = JSON.parse(File.read(File.expand_path("../dependabot_pr_comment.schema.json", __dir__)))
    %w[manual_checks unverified].each do |k|
      item = schema.dig("properties", k, "items")
      assert_equal %w[ci_can_tell text], item.fetch("required").sort, k
      assert_equal "boolean", item.dig("properties", "ci_can_tell", "type"), k
    end
  end
end
