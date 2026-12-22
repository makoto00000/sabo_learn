# 2026-12-21: the script decides whether a PR is merged without a person.
# Claude's answers can only stop a merge, and anything unknown stops it too.
require "minitest/autorun"
require "time"
require_relative "../automerge"

class AutomergeTest < Minitest::Test
  NOW = Time.parse("2026-12-21T00:00:00Z")
  GOOD = { updates: [{ name: "bcrypt", from: "3.1.20", to: "3.1.22" }], truncated: false, files: ["backend/Gemfile", "backend/Gemfile.lock"],
           ci: [{ "name" => "Backend Test", "conclusion" => "success" }], node: [],
           published: { "bcrypt" => "2026-12-01T00:00:00Z" }, decisions: 0, screens: 0, now: NOW }.freeze

  def reasons(**change) = Automerge.reasons(**GOOD, **change)

  def test_nothing_stops_a_pr_that_meets_every_condition
    assert_empty reasons
  end

  def test_a_major_update_stops_it
    out = reasons(updates: [{ name: "jwt", from: "2.8.1", to: "3.4.0" }], published: { "jwt" => "2026-12-01T00:00:00Z" })
    assert_equal ["majorの更新を含む（jwt 2.8.1 → 3.4.0）"], out
  end

  def test_ci_must_have_run_and_passed
    assert_equal ["CIが通っていない（Backend Test: 失敗）"], reasons(ci: [{ "name" => "Backend Test", "conclusion" => "failure" }])
    assert_equal ["CIが通っていない（Backend Test: まだ終わっていない）"], reasons(ci: [{ "name" => "Backend Test", "conclusion" => "unfinished" }])
    assert_equal ["このPRで走るCIがない"], reasons(ci: [])
    assert_equal ["CIの結果が分からない"], reasons(ci: nil)
  end

  def test_node_versions_must_be_in_range
    result = { "dir" => "app", "updates" => [{ "name" => "a", "ok" => true }], "indirect" => [] }
    assert_empty reasons(node: [result])
    assert_equal ["Nodeの版が対応範囲の外（a）"], reasons(node: [result.merge("updates" => [{ "name" => "a", "ok" => false }])])
    assert_equal ["Nodeの版が対応範囲の外（b）"], reasons(node: [result.merge("indirect" => [{ "name" => "b" }])])
    assert_equal ["Nodeの版が対応範囲に入るか分からない"], reasons(node: [result.merge("unknown" => true)])
    assert_equal ["Nodeの版が対応範囲に入るか分からない"], reasons(node: nil)
  end

  def test_every_update_must_be_known
    assert_equal ["PRの本文が途中で切れていて、更新の一部が分からない"], reasons(truncated: true)
    assert_equal ["更新するパッケージが分からない"], reasons(updates: [], published: {})
  end

  def test_every_version_must_be_seven_days_old
    assert_empty reasons(published: { "bcrypt" => "2026-12-14T00:00:00Z" })
    assert_equal ["公開から7日たっていない（bcrypt）"], reasons(published: { "bcrypt" => "2026-12-14T00:00:01Z" })
    assert_equal ["公開日が分からない（bcrypt）"], reasons(published: {})
    assert_equal ["公開日が分からない（bcrypt）"], reasons(published: { "bcrypt" => nil })
  end

  def test_anything_left_to_a_person_stops_it
    assert_equal ["人が決めることが1件ある", "画面で確かめることが2件ある"], reasons(decisions: 1, screens: 2)
  end

  def test_an_unknown_investigation_stops_it
    assert_equal ["AIの調査結果が分からない"], reasons(decisions: nil, screens: nil)
  end

  # Workflow files hold the Claude token and the right to merge, so a person reads changes to them.
  def test_only_dependency_files_may_change
    assert_empty reasons(files: ["frontend/app/package.json", "frontend/app/package-lock.json"])
    assert_equal ["依存の宣言とlockfile以外のファイルを変える（.github/workflows/a.yml）"],
                 reasons(files: ["backend/Gemfile.lock", ".github/workflows/a.yml"])
    assert_equal ["依存の宣言とlockfile以外のファイルを変える（backend/app/Gemfile.rb）"], reasons(files: ["backend/app/Gemfile.rb"])
    assert_equal ["変えるファイルが分からない"], reasons(files: [])
  end

  def test_judge_reads_the_pr
    pr = { "body" => "Bumps the g group with 2 updates:\n\nUpdates `bcrypt` from 3.1.20 to 3.1.22\n", "files" => [{ "path" => "backend/Gemfile.lock" }] }
    out = Automerge.judge(pr, **GOOD.slice(:ci, :node, :published, :decisions, :screens, :now))
    assert_equal ["PRの本文が途中で切れていて、更新の一部が分からない"], out
  end

  def test_checks_covered_by_e2e_need_a_successful_e2e_run
    e2e = { "name" => "E2E Test", "conclusion" => "success" }
    assert_empty reasons(covered: 2, ci: [e2e])
    assert_equal ["E2Eに任せた確認が2件あるが、E2Eが成功していない"], reasons(covered: 2)
    assert_includes reasons(covered: 2, ci: [e2e.merge("conclusion" => "failure")]), "E2Eに任せた確認が2件あるが、E2Eが成功していない"
    assert_includes reasons(covered: 2, ci: nil), "E2Eに任せた確認が2件あるが、E2Eが成功していない"
  end

  def test_all_reasons_are_listed_together
    assert_equal 2, reasons(ci: [], screens: 1).size
  end

  def test_ecosystem_comes_from_the_changed_files
    assert_equal :npm, Automerge.ecosystem(["frontend/app/package.json", "frontend/app/package-lock.json"])
    assert_equal :rubygems, Automerge.ecosystem(["backend/Gemfile.lock"])
    assert_equal :github, Automerge.ecosystem([".github/workflows/a.yml"])
  end

  def test_published_at_reads_each_registrys_format
    npm = '{"time":{"1.0.0":"2026-01-01T00:00:00Z"}}'
    gems = '[{"number":"2.0.0","created_at":"2026-02-02T00:00:00Z"}]'
    update = ->(to) { { name: "@x/y", to: to, repo: "o/r" } }
    seen = []
    get = ->(body) { ->(url) { seen << url; body } }
    assert_equal "2026-01-01T00:00:00Z", Automerge.published_at(:npm, update.call("1.0.0"), get: get.call(npm))
    assert_equal "2026-02-02T00:00:00Z", Automerge.published_at(:rubygems, update.call("2.0.0"), get: get.call(gems))
    assert_nil Automerge.published_at(:npm, update.call("9.9.9"), get: get.call(npm))
    assert_nil Automerge.published_at(:npm, update.call("1.0.0"), get: get.call(nil))
    assert_nil Automerge.published_at(:npm, update.call("1.0.0"), get: get.call("<html>"))
    assert_equal "https://registry.npmjs.org/@x%2Fy", seen.first
  end
end
