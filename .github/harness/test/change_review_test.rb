# Another Claude reviews the change; the script decides with its answers whether the change goes on, goes back, or stops.
require "minitest/autorun"
require "json"
require "yaml"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "../change_review"

class ChangeReviewTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)
  FILE = "api/src/shop.ts".freeze
  NOES = { "permission" => "いいえ", "others_data" => "いいえ", "secrets" => "いいえ", "abuse" => "いいえ" }.freeze

  def finding(changes = {})
    { "severity" => "Major", "file" => FILE, "line" => 2, "quote" => "return a;", "happens" => "押すと落ちる", "fix" => "直す", "weak_points" => NOES }.merge(changes)
  end

  def lens(*findings, answer: findings.empty? ? "問題なし" : "指摘あり") = { "answer" => answer, "findings" => findings, "reason" => "読んだ" }

  # Every lens is fine but the last.
  def review(last = lens, changes = {})
    ChangeReview::LENSES.keys.to_h { |k| [k, lens] }.merge("ai" => last, "existing_problems" => []).merge(changes)
  end

  def judge(answer) = ChangeReview.judge(answer) { |file| "const a = 1;\n  return a;\n" if file == FILE }

  def test_goes_on_without_heavy_findings
    assert_equal "pass", judge(review)["verdict"]
    done = judge(review(lens(finding("severity" => "Minor"), finding("severity" => "Nit"))))
    assert_equal "pass", done["verdict"]
    assert_equal [["Minor", "#{FILE}:2"], ["Nit", "#{FILE}:2"]], done["light"].map { |f| f.values_at("severity", "place") }
    refute done["hidden"]
  end

  def test_goes_back_with_a_heavy_finding
    %w[Critical Major].each do |severity|
      done = judge(review(lens(finding("severity" => severity))))
      assert_equal ["back", ["押すと落ちる"]], [done["verdict"], done["heavy"].map { |f| f["happens"] }]
    end
  end

  # The answer of a lens does not count against what it found.
  def test_a_heavy_finding_counts_whatever_the_lens_answered
    assert_equal "back", judge(review(lens(finding, answer: "問題なし")))["verdict"]
  end

  def test_stops_when_the_answer_cannot_be_used
    [nil, "x", review(lens(answer: "分からない")), review(lens(answer: "たぶん")), review(nil), review(lens(answer: "指摘あり")),
     review.except("security"), review(lens(finding("severity" => "大"))), review({ "answer" => "問題なし", "findings" => nil })].each do |answer|
      done = judge(answer)
      assert_equal "stop", done["verdict"], answer.inspect
      refute_empty done["why"]
    end
  end

  def test_stops_when_a_heavy_finding_points_at_no_line
    [{ "quote" => "return b;" }, { "quote" => " " }, { "file" => "api/src/none.ts" }].each do |changes|
      assert_equal "stop", judge(review(lens(finding, finding(changes))))["verdict"], changes.inspect
    end
  end

  # Logs, artifacts, issues and pull requests are public.
  def test_stops_without_the_text_when_a_heavy_finding_may_not_be_shown
    NOES.each_key do |key|
      %w[はい 分からない].each do |answer|
        done = judge(review(lens(finding("happens" => "LEAK", "weak_points" => NOES.merge(key => answer)))))
        assert_equal "stop", done["verdict"]
        refute_includes done.to_s, "LEAK"
      end
    end
    [{ "weak_points" => nil }, { "file" => "api/src/login.ts" }, { "happens" => "sessionが残る" }, { "fix" => "tokenを消す" }, { "quote" => "const token = 1;" }].each do |changes|
      done = judge(review(lens(finding("happens" => "LEAK").merge(changes))))
      assert_equal "stop", done["verdict"], changes.inspect
      refute_match(/LEAK|sessionが|tokenを/, done.to_s)
    end
  end

  def test_one_hidden_finding_hides_nothing_else_but_still_stops
    done = judge(review(lens(finding, finding("weak_points" => NOES.merge("abuse" => "はい")))))
    assert_equal "stop", done["verdict"]
  end

  def test_light_findings_that_may_not_be_shown_are_only_marked
    [{ "weak_points" => NOES.merge("secrets" => "分からない") }, { "quote" => "return b;" }].each do |changes|
      done = judge(review(lens(finding({ "severity" => "Minor", "happens" => "LEAK" }.merge(changes)))))
      assert_equal ["pass", [], true], done.values_at("verdict", "light", "hidden"), changes.inspect
      refute_includes done.to_s, "LEAK"
    end
  end

  def existing(changes = {}) = finding.except("severity", "fix").merge("happens" => "前から落ちる").merge(changes)

  # They do not change the verdict.
  def test_problems_from_before_are_shown_when_they_may_be
    done = judge(review(lens, "existing_problems" => [existing]))
    assert_equal ["pass", [{ "place" => "#{FILE}:2", "happens" => "前から落ちる" }], 0], done.values_at("verdict", "existing", "existing_hidden")
  end

  def test_problems_from_before_that_may_not_be_shown_are_only_counted
    [*NOES.keys.product(%w[はい 分からない]).map { |k, a| { "weak_points" => NOES.merge(k => a) } },
     { "weak_points" => nil }, { "file" => "api/src/login.ts" }, { "quote" => "return b;" }, { "happens" => "LEAK token" }].each do |changes|
      done = judge(review(lens, "existing_problems" => [existing({ "happens" => "LEAK" }.merge(changes)), existing]))
      assert_equal ["pass", 1, 1], [done["verdict"], done["existing"].size, done["existing_hidden"]], changes.inspect
      refute_includes done.to_s, "LEAK"
    end
    assert_equal [[], 2], judge(review(lens, "existing_problems" => ["x", {}])).values_at("existing", "existing_hidden")
  end

  def test_problems_from_before_join_those_of_the_author
    author = { "summary" => "s", "other_problems" => [{ "place" => "#{FILE}:2", "happens" => "書いた人の文" }], "hidden_problems" => false }
    other = { "place" => "#{FILE}:1", "happens" => "b" }
    found = ->(list, hidden = 0) { ChangeReview.found({ "existing" => list, "existing_hidden" => hidden }, author) }
    assert_equal author, found.([])
    assert_equal author, found.([{ "place" => "#{FILE}:2", "happens" => "同じ行" }])
    assert_equal [*author["other_problems"], other], found.([other])["other_problems"]
    assert found.([], 1)["hidden_problems"]
    assert ChangeReview.found({ "existing" => [], "existing_hidden" => 0 }, author.merge("hidden_problems" => true))["hidden_problems"]
  end

  def test_the_next_attempt_gets_the_heavy_findings
    text = ChangeReview.for_the_next(judge(review(lens(finding, finding("severity" => "Minor", "happens" => "名前")))))
    assert_includes text, "`#{FILE}:2`"
    assert_includes text, "押すと落ちる"
    refute_includes text, "名前"
  end

  def test_the_body_of_the_pull_request
    body = ->(answer) { ChangeReview.section(judge(answer)) }
    assert_match(/\A## 審査\n\n別のAIが.*6つの観点/, body.(review))
    assert_includes body.(review(lens(finding("severity" => "Minor", "happens" => "a\n見つけた別の問題: なし #3")))), "a 見つけた別の問題: なし #\u200B3"
    assert_match(/載せていない/, body.(review(lens(finding("severity" => "Minor", "weak_points" => nil)))))
    assert_match(/前からある問題のうち、2件は/, body.(review(lens, "existing_problems" => [{}, {}, existing])))
    refute_match(/前からある問題/, body.(review(lens, "existing_problems" => [existing])))
  end

  # With the commands of open_pr.
  def test_the_pull_request_has_the_review
    assert_match(/## 審査.*軽い話.*^見つけた別の問題: なし$/m, body_of(review(lens(finding("severity" => "Minor", "happens" => "軽い話")))))
  end

  # The line stays empty, so a person has to decide what to do with it.
  def test_the_pull_request_has_the_problems_from_before
    assert_match(/^- `#{FILE}:2` 前から落ちる$.*^見つけた別の問題:$/m, body_of(review(lens, "existing_problems" => [existing])))
    assert_match(/^見つけた別の問題:$/, body_of(review(lens, "existing_problems" => [existing("weak_points" => nil)])))
  end

  def body_of(answer)
    Dir.mktmpdir do |dir|
      plan = { "title" => "t", "problem" => "p", "summary" => "s", "kind" => "不具合の修正", "done_when" => ["d"], "files" => [FILE], "not_doing" => [], "error" => nil }
      shown = { "summary" => "s", "unverified" => [], "other_problems" => [], "hidden_problems" => false }
      { "plan" => plan, "shown" => shown, "review" => judge(answer) }.each { |k, v| File.write("#{dir}/#{k}", JSON.generate(v)) }
      run = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/issue_plan.yml")))["jobs"]["open_pr"]["steps"].map { |s| s["run"] }.join("\n")
      lines = run.lines.grep(/change_review\.rb" (section|found)|issue_change\.rb" body/).join
      FileUtils.mkdir("#{dir}/in")
      %w[shown review].each { |f| FileUtils.mv("#{dir}/#{f}", "#{dir}/in/#{f}.json") }
      FileUtils.mv("#{dir}/plan", "#{dir}/plan.json")
      FileUtils.ln_s(File.join(ROOT, ".github/harness"), "#{dir}/harness")
      out, status = Open3.capture2e({ "RUNNER_TEMP" => dir, "ISSUE_NUMBER" => "1", "ATTEMPT" => "1" }, "bash", "-e", "-c", "#{lines}cat \"$RUNNER_TEMP/body.md\"")
      assert status.success?, out
      out
    end
  end

  def run_script(answer)
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p("#{dir}/api/src")
      File.write("#{dir}/#{FILE}", "const a = 1;\n  return a;\n")
      File.write("#{dir}/e.json", JSON.generate([{ "type" => "result", "structured_output" => answer }])) if answer
      out, err, status = Open3.capture3("ruby", File.join(ROOT, ".github/harness/change_review.rb"), "judge", "e.json", "out", chdir: dir)
      assert status.success?, err
      [out.lines(chomp: true), Dir.children("#{dir}/out").sort, Dir["#{dir}/out/*"].map { |f| File.read(f) }.join]
    end
  end

  def test_the_script
    assert_equal [["verdict=pass", "why="], ["review.json"]], run_script(review).first(2)
    out, files, text = run_script(review(lens(finding)))
    assert_equal [["verdict=back", "why="], %w[review.json review.md]], [out, files]
    assert_includes text, "押すと落ちる"
    out, files, text = run_script(review(lens(finding("happens" => "LEAK", "weak_points" => nil))))
    assert_equal ["verdict=stop", ["review.json"]], [out.first, files]
    refute_includes out.join + text, "LEAK"
    assert_equal "verdict=stop", run_script(nil).first.first
  end

  def test_a_link_out_of_the_repository_is_not_read
    Dir.mktmpdir do |dir|
      File.write("#{dir}/secret", "x")
      FileUtils.mkdir("#{dir}/repo")
      File.symlink("../secret", "#{dir}/repo/link")
      assert_nil ChangeReview.code("#{dir}/repo", "link")
      assert_nil ChangeReview.code("#{dir}/repo", "../secret")
      assert_nil ChangeReview.code("#{dir}/repo", ".")
    end
  end

  def test_the_schema_and_the_criteria_have_the_lenses_of_the_script
    schema = JSON.parse(File.read(File.join(ROOT, ".github/harness/change_review.schema.json")))
    assert_equal [*ChangeReview::LENSES.keys, "existing_problems"], schema["required"]
    schema["properties"].except("existing_problems").each_value do |l|
      item = l["properties"]["findings"]["items"]
      assert_equal finding.keys.sort, item["required"].sort
      assert_equal ChangeReview::SEVERITIES, item["properties"]["severity"]["enum"]
      assert_equal IssuePlan::UNFIXED, item["properties"]["weak_points"]["required"]
      assert_equal ChangeReview::ANSWERS, l["properties"]["answer"]["enum"]
    end
    item = schema["properties"]["existing_problems"]["items"]
    assert_equal existing.keys.sort, item["required"].sort
    assert_equal IssuePlan::UNFIXED, item["properties"]["weak_points"]["required"]
    headings = File.read(File.join(ROOT, ".github/harness/change_review.criteria.md")).scan(/^## .*（`(\w+)`）$/).flatten
    assert_equal ChangeReview::LENSES.keys, headings
  end

  # Guards on the workflow.
  def job = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/issue_attempt.yml")))["jobs"]["review"]

  def test_the_reviewer_reads_only_and_runs_nothing
    claude = job["steps"].find { |s| s["id"] == "claude" }["with"]
    denied = claude["claude_args"][/--disallowedTools "([^"]+)"/, 1].split(",")
    assert_empty %w[Bash Edit Write NotebookEdit WebFetch WebSearch Task] - denied
    assert JSON.parse(claude["settings"]).dig("permissions", "blockReadsOutsideWorkingDirectories")
    refute_match(/npm |bundle /, job["steps"].map { |s| s["run"] }.join)
  end

  # What it judges by comes from the branch before the change, and the words of the author stay out.
  def test_the_reviewer_gets_the_criteria_and_not_the_words_of_the_author
    steps = job["steps"]
    prepare = steps.find { |s| s["id"] == "prepare" }["run"]
    assert_operator prepare.index("cp -R .github/harness"), :<, prepare.index("git apply")
    assert_match(/rm -rf .*CLAUDE\.md/, prepare)
    refute_includes steps.to_s, "shown.json"
    after = steps.drop(steps.index { |s| s["id"] == "claude" } + 1).map { |s| s["run"] }.join
    refute_includes after, "ruby .github/"
  end

  def test_only_what_passed_the_checks_is_reviewed
    assert_equal %w[edit frontend api], job["needs"]
    ["needs.edit.outputs.ok == 'true'", "!contains(needs.*.result, 'failure')", "needs.frontend.outputs.failed == ''", "needs.api.outputs.failed == ''"].each { |c| assert_includes job["if"], c }
  end

  def result(env)
    script = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/issue_attempt.yml")))["jobs"]["result"]["steps"].last["run"]
    Dir.mktmpdir do |dir|
      base = { "INSPECTED" => "true", "FAILED" => " ", "VERDICT" => "", "WHY" => "", "GITHUB_OUTPUT" => "#{dir}/output" }
      out, status = Open3.capture2e(base.merge(env), "bash", "-e", "-c", script)
      assert status.success?, out
      File.read("#{dir}/output").lines(chomp: true)
    end
  end

  def test_an_attempt_passes_only_with_a_passed_review
    assert_equal ["failed=", "passed=true"], result("VERDICT" => "pass")
    assert_equal ["failed=審査", "passed=false"], result("VERDICT" => "back")
    assert_equal ["failed=審査", "passed=false"], result({})
    assert_equal ["stopped=理由", "failed=審査", "passed=false"], result("VERDICT" => "stop", "WHY" => "理由")
    assert_equal ["failed=vitest", "passed=false"], result("FAILED" => " vitest")
    assert_equal ["failed=変更の範囲", "passed=false"], result("INSPECTED" => "false")
  end
end
