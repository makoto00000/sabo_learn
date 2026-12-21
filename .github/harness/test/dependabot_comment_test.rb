require "minitest/autorun"
require_relative "../dependabot_comment"

class DependabotCommentTest < Minitest::Test
  DATA = {
    "summary" => "railsを7.1.3から7.1.5に上げる", "risk" => "low",
    "breaking_changes" => ["非推奨の警告が増える"],
    "usages" => [{ "path" => "backend/Gemfile", "note" => "直接の依存" }],
    "manual_checks" => ["ログインできるか"],
    "unverified" => ["v5のリリースノートが見つからなかった"]
  }.freeze

  def test_render_starts_with_marker
    assert DependabotComment.render(DATA, run_url: "u").start_with?(DependabotComment::MARKER)
  end

  def test_render_includes_fixed_headings_and_values
    body = DependabotComment.render(DATA, run_url: "u")
    ["## 概要", "## 危険度", "## 破壊的変更", "## 使っている箇所", "## 人が確かめること", "## AIが確かめられなかったこと"].each { |h| assert_includes body, h }
    assert_includes body, "low"
    assert_includes body, "`backend/Gemfile`"
  end

  def test_render_empty_lists
    body = DependabotComment.render(DATA.merge("breaking_changes" => [], "usages" => []), run_url: "u")
    assert_equal 2, body.scan("なし").size
  end

  def test_render_failure
    body = DependabotComment.render(nil, run_url: "https://example/run/1")
    assert body.start_with?(DependabotComment::MARKER)
    assert_includes body, "AIの調査に失敗した"
    assert_includes body, "https://example/run/1"
  end

  def test_find_comment_id_returns_bot_comment
    comments = [{ "id" => 1, "user" => { "login" => "github-actions[bot]" }, "body" => "#{DependabotComment::MARKER}\nold" }]
    assert_equal 1, DependabotComment.find_comment_id(comments)
  end

  def test_find_comment_id_nil_when_absent
    assert_nil DependabotComment.find_comment_id([])
  end

  def test_find_comment_id_ignores_other_authors
    comments = [{ "id" => 2, "user" => { "login" => "someone" }, "body" => DependabotComment::MARKER }]
    assert_nil DependabotComment.find_comment_id(comments)
  end

  # 2026-12-18: each merge makes Dependabot rebase the other PRs, and every rebase reran the investigation.
  PR = { "title" => "bump jwt from 2.8.1 to 3.4.0",
         "body" => "Bumps [jwt](https://x) from 2.8.1 to 3.4.0.\n<details>notes A</details>\nUpdates `faker` from 3.3.1 to 3.8.0" }.freeze

  def test_update_key_ignores_text_other_than_the_version_lines
    other = PR.merge("body" => "Updates `faker` from 3.3.1 to 3.8.0\nnotes B\nBumps [jwt](https://x) from 2.8.1 to 3.4.0.")
    assert_equal DependabotComment.update_key(PR), DependabotComment.update_key(other)
  end

  # 2026-12-18: a changed prompt or schema must lead to a fresh investigation.
  def test_update_key_changes_with_the_salt
    refute_equal DependabotComment.update_key(PR, salt: "a"), DependabotComment.update_key(PR, salt: "b")
  end

  def test_render_without_unverified_still_works_for_old_data
    data = DATA.reject { |k, _| k == "unverified" }
    assert_includes DependabotComment.render(data, run_url: "u"), "## AIが確かめられなかったこと\nなし"
  end

  def test_update_key_changes_when_a_version_changes
    other = PR.merge("body" => PR["body"].sub("3.8.0", "3.9.0"))
    refute_equal DependabotComment.update_key(PR), DependabotComment.update_key(other)
  end

  def test_render_embeds_the_key_on_success
    body = DependabotComment.render(DATA, run_url: "u", key: "abc123")
    assert body.start_with?(DependabotComment::MARKER)
    assert_equal "abc123", DependabotComment.existing_key([bot_comment(body)])
  end

  def test_failure_comment_has_no_key_so_the_next_run_retries
    body = DependabotComment.render(nil, run_url: "u", key: "abc123")
    assert_nil DependabotComment.existing_key([bot_comment(body)])
  end

  def test_existing_key_ignores_other_authors
    body = DependabotComment.render(DATA, run_url: "u", key: "abc123")
    assert_nil DependabotComment.existing_key([{ "id" => 3, "user" => { "login" => "someone" }, "body" => body }])
  end

  def bot_comment(body) = { "id" => 9, "user" => { "login" => "github-actions[bot]" }, "body" => body }

  # 2026-12-18: #127 put "CIが通れば確認できる" under unverified. Claude now marks each item
  # with ci_can_tell, and the script moves those out of the human-facing lists.
  def test_items_that_ci_can_tell_move_to_a_folded_section
    data = DATA.merge(
      "manual_checks" => [{ "text" => "ログインを手で試す", "ci_can_tell" => false },
                          { "text" => "ビルドが通るか", "ci_can_tell" => true }],
      "unverified" => [{ "text" => "ESM化の影響", "ci_can_tell" => true }]
    )
    body = DependabotComment.render(data, run_url: "u")
    human = body[/## 人が確かめること\n(.*?)\n\n/m, 1]
    assert_equal "- ログインを手で試す", human
    assert_includes body, "## AIが確かめられなかったこと\nなし"
    folded = body[%r{<details>.*</details>}m]
    assert_includes folded, "ビルドが通るか"
    assert_includes folded, "ESM化の影響"
  end

  def test_no_folded_section_when_nothing_is_left_to_ci
    refute_includes DependabotComment.render(DATA, run_url: "u"), "<details>"
  end

  # 2026-12-21: the script states how CI ended; Claude only explains why it failed.
  CI = [{ "name" => "Frontend Test", "conclusion" => "failure", "url" => "https://example/runs/1", "failed_jobs" => [] },
        { "name" => "Backend Test", "conclusion" => "success", "url" => "https://example/runs/2", "failed_jobs" => [] }].freeze

  def ci_section(body) = body[/## CIの結果\n(.*?)\n\n/m, 1]

  def test_ci_section_states_the_results_and_claudes_cause_of_the_failure
    data = DATA.merge("ci_failures" => [{ "ci" => "Frontend Test", "cause" => "withSentryConfigがなくなった" }])
    assert_equal "- 失敗: [Frontend Test](https://example/runs/1)\n  - 原因（AIの読み取り）: withSentryConfigがなくなった\n" \
                 "- 成功: [Backend Test](https://example/runs/2)",
                 ci_section(DependabotComment.render(data, run_url: "u", ci: CI))
  end

  # Claude must not be able to turn a passing CI into a failure.
  def test_ci_section_drops_causes_for_ci_that_did_not_fail
    data = DATA.merge("ci_failures" => [{ "ci" => "Backend Test", "cause" => "落ちたはず" }])
    refute_includes DependabotComment.render(data, run_url: "u", ci: CI), "落ちたはず"
  end

  def test_ci_section_shows_unfinished_and_missing_runs
    ci = [{ "name" => "A", "conclusion" => "unfinished", "url" => "https://example/a" }, { "name" => "B", "conclusion" => "missing", "url" => nil }]
    assert_equal "- まだ終わっていない: [A](https://example/a)\n- 実行が見つからない: B",
                 ci_section(DependabotComment.render(DATA, run_url: "u", ci: ci))
  end

  def test_ci_section_when_no_ci_runs
    assert_equal "このPRで走るCIはない", ci_section(DependabotComment.render(DATA, run_url: "u", ci: []))
  end

  def test_no_ci_section_without_ci_data
    refute_includes DependabotComment.render(DATA, run_url: "u"), "## CIの結果"
  end
end
