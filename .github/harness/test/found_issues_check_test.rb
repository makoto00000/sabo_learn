# 2026-12-22: "nothing found" and "forgot to report" looked the same, so every pull request must say which.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../found_issues_check"
require_relative "../ci_results"

class FoundIssuesCheckTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)

  def error(body, existing: [157, 158])
    FoundIssuesCheck.error(body) { |n| existing.include?(n) }
  end

  def test_none_or_existing_issues_pass
    ["見つけた別の問題: なし", "## x\r\n\r\n見つけた別の問題: なし\r\n", "- 見つけた別の問題：#157、#158", "見つけた別の問題: #157, #158"].each do |body|
      assert_nil error(body), body
    end
  end

  def test_a_missing_or_empty_line_fails
    [nil, "", "本文だけ", "見つけた別の問題:", "見つけた別の問題:\nなし", "見つけた別の問題: <!-- なし -->"].each { |b| refute_nil error(b), b.inspect }
  end

  def test_anything_else_fails
    ["見つけた別の問題: あり", "見つけた別の問題: #157 など", "見つけた別の問題: なし #157", "見つけた別の問題: 157"].each { |b| refute_nil error(b), b }
  end

  def test_an_issue_that_does_not_exist_fails
    assert_match(/#999/, error("見つけた別の問題: #157, #999"))
  end

  def test_examples_in_comments_and_code_do_not_count
    refute_nil error("<!-- 見つけた別の問題: なし -->")
    refute_nil error("```\n見つけた別の問題: なし\n```")
  end

  def test_every_line_must_be_right
    refute_nil error("見つけた別の問題: なし\n見つけた別の問題:")
  end

  def test_the_template_fails_until_it_is_filled_in
    template = File.read(File.join(ROOT, ".github/pull_request_template.md"))
    refute_nil error(template)
    assert_nil error(template.sub(/^見つけた別の問題:.*$/, "見つけた別の問題: なし"))
  end

  # The body becomes the commit message, and an HTML comment would stay in it.
  def test_the_template_asks_why_first_and_has_no_comments
    template = File.read(File.join(ROOT, ".github/pull_request_template.md"))
    assert template.start_with?("## なぜ")
    refute_includes template, "<!--"
  end

  # It is skipped on Dependabot's pull requests, and says nothing about the code.
  def test_the_auto_merge_verdict_does_not_count_this_check
    assert_includes CiResults::NOT_CI, "found_issues_check.yml"
    assert_includes CiResults::NOT_CI, "dependabot_pr_comment.yml"
    CiResults::NOT_CI.each { |f| assert_path_exists File.join(ROOT, ".github/workflows", f) }
  end

  def test_the_workflow_runs_again_when_the_body_is_edited
    wf = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/found_issues_check.yml")))
    assert_includes wf[true]["pull_request"]["types"], "edited"
    assert_equal({ "contents" => "read", "issues" => "read", "pull-requests" => "read" }, wf["permissions"])
  end

  # Runs the script with a gh that answers what is given here.
  def run_check(pull:, ok: true)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/body", pull)
      File.write("#{dir}/gh", <<~SH)
        #!/bin/sh
        case "$2" in
          repos/a/b/pulls/223) cat "#{dir}/body"; exit #{ok ? 0 : 1} ;;
          repos/a/b/issues/224) echo false ;;
          *) echo "unexpected: $*" >&2; exit 1 ;;
        esac
      SH
      File.chmod(0o755, "#{dir}/gh")
      env = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "REPO" => "a/b", "NUMBER" => "223", "BODY" => nil }
      out, status = Open3.capture2e(env, "ruby", File.join(ROOT, ".github/harness/found_issues_check.rb"))
      [status.success?, out]
    end
  end

  # 2027-01-01, #223: a run that waited for an approval judged the body from before the numbers were written.
  def test_the_body_is_read_now_and_not_from_the_event
    wf = File.read(File.join(ROOT, ".github/workflows/found_issues_check.yml"))
    assert_includes wf, "NUMBER: ${{ github.event.pull_request.number }}"
    refute_includes wf, "pull_request.body"

    assert run_check(pull: "見つけた別の問題: #224\n")[0]
    refute run_check(pull: "見つけた別の問題:\n")[0]
    passed, out = run_check(pull: "見つけた別の問題: なし\n", ok: false)
    refute passed
    assert_match(/本文を読めなかった/, out)
  end
end
