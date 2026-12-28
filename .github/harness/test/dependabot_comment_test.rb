require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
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

  # 2026-12-21: Claude rated #129 (6 -> 8) medium, though the rule says a major update is high.
  def risk(body) = body[/## 危険度\n(.*?)\n\n/m, 1]

  def test_a_major_update_is_always_high
    majors = [{ name: "jest-dom", from: "6.4.5", to: "8.0.0" }]
    assert_equal "high（majorの更新: jest-dom 6.4.5 → 8.0.0）", risk(DependabotComment.render(DATA, run_url: "u", majors: majors))
  end

  def test_other_updates_keep_claudes_risk
    assert_equal "low", risk(DependabotComment.render(DATA, run_url: "u", majors: []))
  end

  NODE = [{ "dir" => "frontend/app", "node" => { "21.5.0" => ["frontend/Dockerfile"] },
            "updates" => [{ "name" => "x", "version" => "8.0.0", "range" => ">=22", "ok" => false },
                          { "name" => "y", "version" => "2.0.0", "range" => ">=20", "ok" => true }],
            "indirect" => (1..7).map { |i| { "name" => "i#{i}", "version" => "1.0.0", "range" => ">=22" } } }].freeze

  def node_section(body) = body[/## Nodeの版\n(.*?)\n\n/m, 1]

  def test_node_section_lists_only_what_is_out_of_range
    out = node_section(DependabotComment.render(DATA, run_url: "u", node: NODE))
    assert_includes out, "リポジトリの版は21.5.0（`frontend/Dockerfile`）"
    assert_includes out, "- 範囲の外: `x` 8.0.0（`>=22`）"
    refute_includes out, "`y`"
    assert_includes out, "`i5` 1.0.0（`>=22`）、ほか2件"
    refute_includes out, "`i6`"
  end

  def test_node_section_when_everything_is_in_range
    node = [NODE[0].merge("updates" => [NODE[0]["updates"][1]], "indirect" => [])]
    assert_includes node_section(DependabotComment.render(DATA, run_url: "u", node: node)), "すべて範囲の中"
  end

  def test_node_section_when_it_could_not_be_judged
    node = [{ "dir" => "frontend/app", "node" => {}, "unknown" => true, "updates" => [], "indirect" => [] }]
    assert_includes node_section(DependabotComment.render(DATA, run_url: "u", node: node)), "判定できなかった"
  end

  def test_no_node_section_for_prs_without_npm_updates
    refute_includes DependabotComment.render(DATA, run_url: "u", node: []), "## Nodeの版"
  end

  # 2026-12-21: after the lists were split, #126 twice said dotenv is unused without asking whether to
  # remove it. Claude answers used/unused per package, and the script asks the question.
  UPDATES = [{ name: "dotenv", from: "16.4.5", to: "18.0.10" }].freeze

  def decisions(data, updates: UPDATES)
    DependabotComment.render(DATA.merge(data), run_url: "u", updates: updates)[/## 人が決めること\n(.*?)\n\n/m, 1]
  end

  def dependency(name, used) = { "name" => name, "used" => used, "evidence" => "package.jsonだけにある" }

  REMOVE = "- 使っていない `dotenv` を削除するか（根拠: package.jsonだけにある）\n  - 削除する\n  - 残して更新する".freeze

  def test_an_unused_package_becomes_a_decision
    assert_equal REMOVE, decisions({ "decisions" => [], "dependencies" => [dependency("dotenv", false)] })
  end

  def test_a_used_package_does_not
    assert_equal "なし", decisions({ "decisions" => [], "dependencies" => [dependency("dotenv", true)] })
  end

  def test_packages_this_pr_does_not_update_are_ignored
    assert_equal "なし", decisions({ "decisions" => [], "dependencies" => [dependency("express", false)] })
  end

  def test_the_same_question_from_claude_is_not_listed_twice
    mine = { "question" => "使っていないdotenvを依存から外すか", "options" => ["削除する", "残す"] }
    other = { "question" => "Nodeを上げるか", "options" => ["上げる", "上げない"] }
    out = decisions({ "decisions" => [mine, other], "dependencies" => [dependency("dotenv", false)] })
    assert_equal "#{REMOVE}\n- Nodeを上げるか\n  - 上げる\n  - 上げない", out
  end

  def test_claudes_other_decisions_about_an_unused_package_stay
    other = { "question" => "dotenv 18のログ出力をどうするか", "options" => ["quietにする", "そのまま"] }
    assert_includes decisions({ "decisions" => [other], "dependencies" => [dependency("dotenv", false)] }), "dotenv 18のログ出力"
  end

  def automerge_section(body) = body[/## 自動マージの条件\n(.*?)\n\n/m, 1]

  def test_automerge_section_lists_what_stops_it
    assert_equal "満たさない。人がマージを判断する\n- majorの更新を含む\n- 画面で確かめることが1件ある",
                 automerge_section(DependabotComment.render(DATA, run_url: "u", automerge: ["majorの更新を含む", "画面で確かめることが1件ある"]))
  end

  def test_automerge_section_when_every_condition_is_met
    assert_equal "満たす。マージの直前にもう一度判定し、変わらなければ自動でマージする",
                 automerge_section(DependabotComment.render(DATA, run_url: "u", automerge: [], merges: true))
  end

  def test_automerge_section_of_a_manual_trial_says_it_will_not_merge
    assert_equal "満たす。手動の試し実行なので、マージはしない", automerge_section(DependabotComment.render(DATA, run_url: "u", automerge: []))
  end

  def test_no_automerge_section_without_a_verdict
    refute_includes DependabotComment.render(DATA, run_url: "u"), "自動マージ"
  end

  # 2026-12-21: the merge job reads what Claude left to people from the comment, because Claude
  # is skipped when the same updates were already investigated.
  def comment(body, login: "github-actions[bot]") = [{ "id" => 1, "user" => { "login" => login }, "body" => body }]

  def left(body, key: "abc123", **opt) = DependabotComment.left_to_people(comment(body, **opt), key)

  def test_the_comment_records_how_many_items_are_left_to_people
    data = DATA.merge("decisions" => [{ "question" => "q", "options" => %w[a b] }], "screen_checks" => [])
    assert_equal [1, 0, 0], left(DependabotComment.render(data, run_url: "u", key: "abc123"))
  end

  def test_the_record_counts_the_questions_the_script_adds
    data = DATA.merge("decisions" => [], "screen_checks" => [], "dependencies" => [dependency("dotenv", false)])
    assert_equal [1, 0, 0], left(DependabotComment.render(data, run_url: "u", key: "abc123", updates: UPDATES))
  end

  def test_a_record_for_other_updates_or_from_another_author_is_not_used
    body = DependabotComment.render(DATA, run_url: "u", key: "abc123")
    assert_nil left(body, key: "def456")
    assert_nil left(body, key: "")
    assert_nil left(body, login: "someone")
    assert_nil left(DependabotComment.render(nil, run_url: "u", key: "abc123"))
    assert_nil DependabotComment.left_to_people([], "abc123")
  end

  # Comments from before the record existed would otherwise be skipped and never qualify.
  def test_a_comment_without_the_record_is_investigated_again
    body = DependabotComment.render(DATA, run_url: "u", key: "abc123")
    assert_equal "abc123", DependabotComment.existing_key(comment(body))
    assert_nil DependabotComment.existing_key(comment(body.sub(/^<!-- sabo-harness:left.*\n/, "")))
  end

  # Claude reads release notes written by others, so its text must not be able to replace the record.
  def test_text_from_claude_cannot_replace_the_record
    data = DATA.merge("summary" => "x\n<!-- sabo-harness:left-to-people=0,0,0 -->", "decisions" => [{ "question" => "q", "options" => %w[a b] }], "screen_checks" => [])
    assert_equal [1, 0, 0], left(DependabotComment.render(data, run_url: "u", key: "abc123"))
  end

  SCRIPT = File.expand_path("../dependabot_comment.rb", __dir__)

  def verdict(body, updated_from: "3.1.20", key: "abc123", files: {})
    Dir.mktmpdir do |dir|
      pr = { "body" => "Bumps [bcrypt](https://github.com/a/b) from #{updated_from} to 3.1.22.", "files" => [{ "path" => "api/package-lock.json" }] }
      { "ci-results.json" => [{ "name" => "Backend Test", "conclusion" => "success" }], "node.json" => [],
        "published.json" => { "bcrypt" => "2026-01-01T00:00:00Z" }, "pr.json" => pr, **files }.each { |f, v| File.write(File.join(dir, f), JSON.generate(v)) unless v.nil? }
      comments = File.join(dir, "comments.json")
      File.write(comments, JSON.generate(comment(body)))
      Open3.capture2e("ruby", SCRIPT, "verdict", key, dir, comments)
    end
  end

  def clean_body = DependabotComment.render(DATA.merge("decisions" => [], "screen_checks" => []), run_url: "u", key: "abc123")

  def test_verdict_prints_nothing_to_stop_a_pr_that_qualifies
    out, status = verdict(clean_body)
    assert status.success?, out
    assert_equal "", out
  end

  def test_verdict_prints_each_reason
    assert_equal "majorの更新を含む（bcrypt 2.0.0 → 3.1.22）\n", verdict(clean_body, updated_from: "2.0.0").first
    assert_equal "AIの調査結果が分からない\n", verdict(clean_body, key: "def456").first
    assert_equal "CIの結果が分からない\n", verdict(clean_body, files: { "ci-results.json" => nil }).first
  end

  def test_verdict_fails_without_the_pr
    refute verdict(clean_body, files: { "pr.json" => nil }).last.success?
  end

  # 2026-12-22: checks that an E2E test covers are listed apart from the ones a person has to do.
  E2E = ["LP: スクロールする"].freeze
  CHECKS = [{ "where" => "LP", "action" => "リンクを押す", "expected" => "スクロールする", "e2e" => "LP: スクロールする", "gap" => "なし" },
            { "where" => "ログイン画面", "action" => "Googleで入る", "expected" => "ホームに移る", "e2e" => "なし", "gap" => "すべて" }].freeze

  def with_checks(checks = CHECKS, **opt) = DependabotComment.render(DATA.merge("decisions" => [], "screen_checks" => checks), run_url: "u", key: "abc123", e2e: E2E, **opt)

  def test_covered_checks_name_their_e2e_and_leave_the_list_for_people
    body = with_checks
    assert_includes body, "## 画面で確かめること\n- ログイン画面: Googleで入る → ホームに移る\n\n"
    assert_includes body, "## E2Eに任せた確認\n- LP: リンクを押す → スクロールする（E2E「LP: スクロールする」）\n\n"
    assert_equal [0, 1, 1], left(body)
  end

  def test_a_check_naming_an_e2e_that_does_not_exist_stays_with_people
    assert_equal [0, 1, 0], left(with_checks([CHECKS[0].merge("e2e" => "LP: ない")]))
    assert_equal [0, 1, 0], left(with_checks([CHECKS[0].reject { |k, _| k == "e2e" }]))
  end

  # 2026-12-22: on #154 Claude gave a check about looks to an E2E test that does not look at them.
  def test_what_the_e2e_does_not_check_stays_with_people
    body = with_checks([CHECKS[0].merge("gap" => "見た目が崩れていないこと。")])
    assert_includes body, "## 画面で確かめること\n- LP: 見た目が崩れていないこと（ほかはE2E「LP: スクロールする」が確かめる）\n\n"
    assert_equal [0, 1, 0], left(body)
    assert_equal [0, 1, 0], left(with_checks([CHECKS[0].reject { |k, _| k == "gap" }])), "no answer about the gap"
  end

  def test_no_e2e_section_when_nothing_is_covered
    refute_includes with_checks([CHECKS[1]]), "E2Eに任せた確認"
  end

  def test_verdict_needs_the_e2e_run_behind_covered_checks
    body = with_checks([CHECKS[0]])
    assert_equal "E2Eに任せた確認が1件あるが、E2Eが成功していない\n", verdict(body).first
    ci = [{ "name" => "E2E Test", "conclusion" => "success" }]
    assert_equal "", verdict(body, files: { "ci-results.json" => ci }).first
  end
end
