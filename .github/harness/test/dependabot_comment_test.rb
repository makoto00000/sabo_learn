require "minitest/autorun"
require_relative "../dependabot_comment"

class DependabotCommentTest < Minitest::Test
  DATA = {
    "summary" => "railsを7.1.3から7.1.5に上げる", "risk" => "low",
    "breaking_changes" => ["非推奨の警告が増える"],
    "usages" => [{ "path" => "backend/Gemfile", "note" => "直接の依存" }],
    "decisions" => [{ "question" => "Nodeを上げるか", "options" => ["22に上げる", "6系に留める"] }],
    "screen_checks" => [{ "where" => "ログイン画面", "action" => "誤ったパスワードで送信する", "expected" => "エラーが出る" }],
    "unverified" => ["v5のリリースノートが見つからなかった"]
  }.freeze

  def test_render_starts_with_marker
    assert DependabotComment.render(DATA, run_url: "u").start_with?(DependabotComment::MARKER)
  end

  def test_render_includes_fixed_headings_and_values
    body = DependabotComment.render(DATA, run_url: "u")
    ["## 概要", "## 危険度", "## 破壊的変更", "## 使っている箇所", "## 人が決めること", "## 画面で確かめること", "## AIが確かめられなかったこと"].each { |h| assert_includes body, h }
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

  # 2026-12-21: with one list for people, #129 mixed "run npm test in the container" into a decision,
  # twice, though the prompt forbade it. Decisions and screen checks now have their own shapes.
  def test_decisions_list_the_question_and_its_options
    body = DependabotComment.render(DATA, run_url: "u")
    assert_includes body, "## 人が決めること\n- Nodeを上げるか\n  - 22に上げる\n  - 6系に留める\n\n"
  end

  def test_screen_checks_say_where_what_and_the_expected_result
    body = DependabotComment.render(DATA, run_url: "u")
    assert_includes body, "## 画面で確かめること\n- ログイン画面: 誤ったパスワードで送信する → エラーが出る\n\n"
  end

  # 2026-12-21: on #131 missing release notes were folded away as "CI will tell".
  def test_unverified_items_are_never_folded
    body = DependabotComment.render(DATA, run_url: "u")
    assert_includes body, "## AIが確かめられなかったこと\n- v5のリリースノートが見つからなかった\n"
    refute_includes body, "<details>"
  end

  def test_ci_section_lists_the_steps_that_did_not_run
    ci = [CI[0].merge("failed_jobs" => [{ "name" => "test", "failed" => ["Rubocop"], "skipped" => ["rspec"] }])]
    assert_equal "- 失敗: [Frontend Test](https://example/runs/1)\n  - 落ちたステップ: Rubocop\n  - 実行されなかったステップ: rspec",
                 ci_section(DependabotComment.render(DATA, run_url: "u", ci: ci))
  end
end
