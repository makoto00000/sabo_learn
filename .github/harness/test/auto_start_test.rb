# 2027-01-01: an error stayed an issue until a person saw it and put ai-implement on it.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "fileutils"
require "yaml"
require_relative "../auto_start"

class AutoStartTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)
  OWNER = "owner".freeze
  LINE = "nothing.go();".freeze

  def body(app: "api", code: nil, detail: "x")
    path = app == "api" ? "api/src/shop.ts" : "frontend/app/src/app/page.tsx"
    "種類: TypeError\n内容: #{detail}\n#{code ? "コード: #{code}" : "メソッド: buy"}\n\nhttps://github.com/a/b/blob/#{"a" * 40}/#{path}#L3\n"
  end

  def issue(number, changes = {})
    { "number" => number, "state" => "open", "title" => "t", "body" => body, "user" => { "login" => IssuePlan::BOT },
      "labels" => [{ "name" => IssuePlan::FOUND }] }.merge(changes)
  end

  def pick(issues, prs: [], started: 0, lines: { "frontend/app/src/app/page.tsx" => ["  #{LINE}\n"] })
    AutoStart.pick(issues, prs, OWNER, started) { |path| lines[path] }
  end

  def test_the_oldest_error_is_started_and_only_one
    number, skipped = pick([issue(9), issue(7), issue(8)])
    assert_equal 7, number
    assert_empty skipped
  end

  def test_an_issue_is_started_once
    done = issue(7, "labels" => [{ "name" => IssuePlan::FOUND }, { "name" => AutoStart::LABEL }])
    assert_equal [8, {}], pick([done, issue(8)])
    assert_equal [nil, {}], pick([done])
  end

  # A person is working on it, or has just started it.
  def test_an_issue_with_the_label_of_a_person_is_left
    assert_nil pick([issue(7, "labels" => [{ "name" => IssuePlan::FOUND }, { "name" => IssuePlan::LABEL }])])[0]
  end

  # Whether to work on these is for a person to decide.
  def test_only_what_the_script_filed
    ["owner", "someone"].each { |who| assert_equal [nil, {}], pick([issue(7, "user" => { "login" => who })]) }
    assert_equal [nil, {}], pick([issue(7, "labels" => [{ "name" => "ai-found" }])])
  end

  def test_what_the_check_would_refuse_is_skipped_with_the_reason
    number, skipped = pick([issue(7, "body" => body(app: "screens", code: LINE, detail: "Minified React error #130")), issue(8)])
    assert_equal 8, number
    assert_match(/React/, skipped[7])
    prs = [1, 2].map { |n| { "headRefName" => "ai/issue-#{n}", "isCrossRepository" => false } }
    assert_nil pick([issue(8)], prs: prs)[0]
  end

  def test_an_error_of_a_screen_needs_its_line_to_be_there_still
    screen = issue(7, "body" => body(app: "screens", code: LINE))
    assert_equal 7, pick([screen])[0]
    [{}, { "frontend/app/src/app/page.tsx" => ["other();\n"] }].each do |lines|
      number, skipped = pick([screen], lines: lines)
      assert_nil number
      assert_match(/コード/, skipped[7])
    end
    long = issue(7, "body" => body(app: "screens", code: "x" * ScreenErrors::MAX_CODE))
    assert_equal 7, pick([long], lines: { "frontend/app/src/app/page.tsx" => ["  #{"x" * 300}\n"] })[0]
  end

  def test_not_more_than_three_a_day
    assert_equal 7, pick([issue(7)], started: 2)[0]
    number, skipped = pick([issue(7)], started: 3)
    assert_nil number
    assert_match(/3回/, skipped[7])
  end

  # Runs the script with a gh that answers what is given here, and returns what it was asked to change.
  def run_script(*options, issues: [issue(7)], runs: 0, label: true, **env)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/issues", issues.map { |i| JSON.generate(i) }.join("\n"))
      File.write("#{dir}/gh", <<~SH)
        #!/bin/sh
        case "$*" in
          *"/labels?"*) echo '{"name":"#{AutoStart::LABEL}"}' ;;
          "api --paginate"*issues*) cat "#{dir}/issues" ;;
          *workflows/issue_plan.yml/runs*) echo '{"total_count":#{runs}}' ;;
          "pr list"*) echo '[]' ;;
          *) cat > /dev/null; echo "$*" >> "#{dir}/changes"; echo '{}'; case "$*" in *labels*) exit #{label ? 0 : 1} ;; esac ;;
        esac
      SH
      File.chmod(0o755, "#{dir}/gh")
      base = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "REPO" => "a/b", "OWNER" => OWNER, "AI_AUTO_START" => "true" }
      out, status = Open3.capture2e(base.merge(env.transform_keys(&:to_s)), "ruby", File.join(ROOT, ".github/harness/auto_start.rb"), *options, chdir: ROOT)
      [out, File.exist?("#{dir}/changes") ? File.readlines("#{dir}/changes", chomp: true) : [], status.success?]
    end
  end

  # Started without the label, it would be started again at the next run.
  def test_the_label_comes_before_the_start
    out, changes, = run_script("--post")
    assert_match(/#7 /, out)
    assert_equal 2, changes.size
    assert_match(%r{repos/a/b/issues/7/labels}, changes[0])
    assert_equal "workflow run issue_plan.yml --repo a/b --ref develop -f issue_number=7 -f post=true", changes[1]

    _, changes, passed = run_script("--post", label: false)
    refute passed
    assert_equal 1, changes.size
  end

  def test_nothing_is_started_by_a_trial_or_without_the_switch
    out, changes, = run_script
    assert_match(/#7 /, out)
    assert_empty changes
    [nil, "", "false", "TRUE"].each do |value|
      out, changes, = run_script("--post", AI_AUTO_START: value)
      assert_empty changes, value.inspect
      assert_match(/AI_AUTO_START/, out)
    end
  end

  def test_runs_of_the_last_day_count
    assert_empty run_script("--post", runs: 3)[1]
  end

  def workflow(name) = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/#{name}.yml")))

  # Starting workflows is a strong permission: cloudflare_deploy.yml can remove everything.
  def test_only_this_job_may_start_workflows
    jobs = workflow("error_issues")["jobs"]
    assert_equal({ "contents" => "read", "issues" => "write", "pull-requests" => "read", "actions" => "write" }, jobs["start"]["permissions"])
    refute_includes jobs["start"].to_s, "secrets."
    refute_includes jobs["start"].to_s, "claude"
    writers = Dir[File.join(ROOT, ".github/workflows/*.yml")].flat_map do |file|
      wf = YAML.safe_load(File.read(file))
      [wf, *wf["jobs"].values].select { |j| j["permissions"].is_a?(String) || j["permissions"]&.fetch("actions", nil) == "write" }.map { File.basename(file) }
    end
    assert_equal ["error_issues.yml"], writers
  end

  def test_only_the_owner_may_remove_everything
    workflow("cloudflare_deploy")["jobs"].each do |name, job|
      guard = job["steps"].first
      assert_equal "${{ inputs.destroy && github.triggering_actor != github.repository_owner }}", guard["if"], name
      assert_includes guard["run"], "exit 1"
    end
  end

  # A person who puts the label on during the run must wait, and is then told about the open pull request.
  # 2027-01-01: the first automatic start (#231) ended at once. claude-code-action refuses a run that a bot started.
  def test_claude_runs_when_the_start_was_automatic
    { "issue_plan" => "plan", "issue_attempt" => "edit" }.each do |name, job|
      step = workflow(name)["jobs"][job]["steps"].find { |s| s["uses"].to_s.start_with?("anthropics/claude-code-action@") }
      assert_equal "github-actions[bot]", step["with"]["allowed_bots"], name
    end
  end

  def test_a_start_by_hand_waits_for_an_automatic_one
    assert_includes workflow("issue_plan")["concurrency"]["group"], "github.event.label.name || (inputs.post && 'ai-implement') || github.ref"
  end
end
