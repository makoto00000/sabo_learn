# A rule goes on only when the code shows that it stops the mistake, and nothing that may describe a weak point is printed.
require "minitest/autorun"
require "json"
require "yaml"
require "tmpdir"
require_relative "../recurrence"

class RecurrenceTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)
  NOES = IssuePlan::UNFIXED.to_h { |k| [k, "いいえ"] }.freeze
  PAGE = "src/app/lp/page.tsx".freeze

  def pull(changes = {})
    repo = { "full_name" => "o/r" }
    { "merged" => true, "base" => { "ref" => "develop", "repo" => repo }, "head" => { "ref" => "ai/issue-177", "repo" => repo }, "user" => { "login" => "github-actions[bot]" } }.merge(changes)
  end

  def refusals(changes = {}, *paths) = Recurrence.refusals(pull(changes), (paths.empty? ? ["frontend/app/#{PAGE}", "frontend/app/__tests__/lp/page.test.tsx"] : paths).map { |p| { "filename" => p } })

  def test_a_merged_fix_of_the_screens_is_taken
    assert_empty refusals
    assert_equal "177", Recurrence.issue(pull)
  end

  def test_others_are_refused
    repo = { "full_name" => "o/r" }
    { "merged" => false, "base" => { "ref" => "main", "repo" => repo }, "user" => { "login" => "someone" }, "head" => { "ref" => "fix/x", "repo" => repo } }.each { |k, v| assert_equal 1, refusals(k => v).size, k }
    assert_equal 1, refusals("head" => { "ref" => "ai/issue-1", "repo" => { "full_name" => "fork/r" } }).size
    assert_equal 1, refusals("head" => { "ref" => "ai/issue-1", "repo" => nil }).size
    [["api/src/shop.ts", "frontend/app/#{PAGE}"], ["frontend/app/__tests__/a.test.tsx"], ["frontend/app/src/lib/auth.ts"]].each { |paths| assert_equal 1, refusals({}, *paths).size, paths.inspect }
  end

  def example(i, changes = {}) = { "feature" => "機能#{i}", "file" => "frontend/app/src/app/x#{i}.tsx", "wrong" => "WRONG#{i}", "right" => "RIGHT#{i}", "why" => "理由#{i}", "difference" => "違い" }.merge(changes)
  def four(changes = {}) = (0..3).map { |i| example(i, i == 3 ? changes : {}) }
  def examples(list, weak = NOES) = Recurrence.examples("examples" => list, "weak_points" => weak)

  def test_examples_go_on_only_when_all_of_them_may_be_shown
    assert_equal [four, nil], examples(four)
    [nil, "x", {}, { "examples" => four.first(3), "weak_points" => NOES }].each { |a| assert_nil Recurrence.examples(a).first }
    [["file", "frontend/app/src/../../../x.tsx"], ["file", "api/src/x.ts"], ["file", "frontend/app/src/x.css"], ["file", "frontend/app/src/auth.ts"], ["why", "tokenが漏れる"]].each { |k, v| assert_nil examples(four(k => v)).first, v }
    NOES.each_key { |k| %w[はい 分からない].each { |a| assert_nil examples(four, NOES.merge(k => a)).first } }
    assert_nil examples(four, nil).first
  end

  def answer(changes = {})
    { "choice" => "ルールを自作する", "mistake" => "名前がない", "reason" => "見分けられる", "files" => "src/**/*.tsx", "others" => [], "existing_rule" => nil,
      "new_rule" => { "name" => "has-name", "code" => "a\nb", "valid" => [], "invalid" => [] }, "weak_points" => NOES }.merge(changes)
  end
  EXISTING = { "choice" => "既存のルールを有効にする", "new_rule" => nil, "existing_rule" => { "name" => "jsx-a11y/x", "options" => "[{\"a\":1}]" } }.freeze

  def test_the_choice
    assert_equal ["rule", nil], Recurrence.answer(answer)
    assert_equal ["rule", nil], Recurrence.answer(answer(EXISTING))
    assert_equal ["none", nil], Recurrence.answer(answer("choice" => "ルールにしない", "new_rule" => nil))
  end

  def test_stops_without_a_usable_answer
    [nil, "x", {}, answer("choice" => "?"), answer("new_rule" => nil), answer(EXISTING.merge("existing_rule" => nil)), answer("weak_points" => nil),
     answer("reason" => "cookieが残る"), *["../x", "A", "a b", ""].map { |n| answer("new_rule" => { "name" => n }) }, *NOES.keys.map { |k| answer("weak_points" => NOES.merge(k => "分からない")) },
     answer("choice" => "ルールにしない", "weak_points" => NOES.merge("abuse" => "はい"))].each { |a| assert_equal "stop", Recurrence.answer(a).first, a.inspect }
  end

  def test_the_rule_for_the_script_that_tries_it
    assert_equal({ "files" => ["src/**/*.tsx"], "made" => answer["new_rule"] }, Recurrence.rule(answer))
    options = ->(text) { Recurrence.rule(answer(EXISTING.merge("existing_rule" => { "name" => "x", "options" => text }))).dig("existing", "options") }
    assert_equal [[{ "a" => 1 }], [{ "a" => 1 }], []], [options.('[{"a":1}]'), options.('{"a":1}'), options.("なし")]
  end

  def hit(set, changes = {}) = { "set" => set, "path" => PAGE, "line" => 5, "end" => 5, "text" => "<input />", "message" => "名前がない" }.merge(changes)
  GOOD = ["before", "wrong 0", "wrong 1", "wrong 2"].freeze
  def judge(*hits, lines: { PAGE => [[5], [5]] }) = Recurrence.judge({ "hits" => hits.map { |h| h.is_a?(String) ? hit(h) : h } }, lines: lines, examples: four, titles: { "abc" => "feat: 前の変更 (#1)" })

  def test_a_good_rule_passes
    done = judge(*GOOD, hit("now", "line" => 9))
    assert_equal ["pass", [], [{ "path" => PAGE, "line" => 9 }], [0, 1, 2]], done.values_at("verdict", "problems", "now", "caught")
  end

  def test_what_sends_a_rule_back
    { "直した場所に違反が出ない" => GOOD - ["before"], "直したあとも、直した場所に違反が出る" => [*GOOD, "after"], "違反の数が減らない" => [*GOOD, hit("after", "line" => 9)],
      "新しい違反が出る" => [*GOOD, hit("past-after abc", "text" => "<select />")], "2つしか止めない" => GOOD.first(3), "正しく書いた例に違反が出る" => [*GOOD, "right 1"] }.each do |words, hits|
      done = judge(*hits)
      assert_equal ["back", 1], [done["verdict"], done["problems"].size], words
      assert_includes done["problems"].first, words
    end
    assert_match(/直した場所に違反が出ない/, judge(*GOOD.drop(1), hit("before", "line" => 20))["problems"].first)
  end

  def test_violations_that_were_there_before_a_past_change_do_not_count
    other = { "text" => "<select />" }
    assert_equal "pass", judge(*GOOD, hit("past-before abc", other), hit("past-after abc", other))["verdict"]
  end

  def test_the_change_that_brought_the_mistake_does_not_count
    assert_equal "pass", judge(*GOOD, "past-after abc")["verdict"]
    assert_equal "back", judge(*GOOD, hit("past-after abc", "path" => "src/other.tsx"))["verdict"]
  end

  # Only the examples that the rule missed, so that it cannot be written for the others.
  def test_the_next_attempt_sees_only_the_missed_examples
    text = judge("before", "wrong 0", "wrong 1")["problems"].join
    assert_match(/WRONG2.*WRONG3/m, text)
    refute_match(/WRONG[01]|RIGHT/, text)
  end

  def test_a_rule_that_does_not_run_goes_back
    [nil, {}, [], { "hits" => "x" }, { "error" => "途中で止まった" }].each { |r| assert_equal "back", Recurrence.judge(r, lines: {}, examples: four, titles: {})["verdict"], r.inspect }
    assert_nil Recurrence.printed("")
    assert_equal({ "hits" => [] }, Recurrence.printed("log\n{\"hits\":[]}\n"))
  end

  def test_stops_without_the_place_when_it_may_be_a_weak_point
    done = judge(*GOOD, hit("now", "path" => "src/lib/auth.ts"))
    assert_equal ["stop", []], done.values_at("verdict", "now")
    refute_includes done.to_s, "auth"
  end

  def test_the_summary
    sum = ->(refused: "", examples: "", log: []) { Recurrence.summary(refused: refused, examples: examples, log: log) }
    assert_match(/作らない.*理由/m, sum.(refused: "- 理由"))
    assert_match(/公開できない/, sum.(examples: Recurrence::HIDDEN))
    back, pass = judge("before"), judge(*GOOD, hit("now", "line" => 9))
    text = sum.(log: [["rule", "", answer, back], ["rule", "", answer(EXISTING), pass]])
    assert_match(/1回目.*has-name（2行）.*満たさなかった.*0つしか止めない.*2回目.*jsx-a11y\/x.*条件を満たした.*3つを止めた.*#{PAGE}:9/m, text)
    refute_includes text, "WRONG"
    assert_match(/ルールにしない: 見分けられる/, sum.(log: [["none", "", answer("choice" => "ルールにしない"), nil]]))
    assert_equal "## 1回目\n\n止まった。#{Recurrence::HIDDEN}\n", sum.(log: [["stop", Recurrence::HIDDEN, nil, nil]])
  end

  # In a repository of its own: a feature, a mistake, another change, and the fix.
  def in_a_repository
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        git = ->(*args) { system("git", *args, out: File::NULL) || flunk(args.inspect) }
        commit = lambda do |title, files|
          files.each { |f, text| FileUtils.mkdir_p(File.dirname(f)) && File.write(f, text) }
          git.("add", "-A")
          git.("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", title)
          `git rev-parse HEAD`.strip
        end
        git.("init", "-q")
        page = "frontend/app/#{PAGE}"
        commit.("start", {})
        commit.("feat: first (#1)", page => "a\nb\nc\n", "api/src/x.ts" => "x")
        commit.("fix: api (#2)", "api/src/x.ts" => "y")
        brought = commit.("feat: page (#3)", page => "a\nbad\nc\n")
        fix = commit.("fix: page (#4)", page => "a\ngood\nmore\nc\n", "frontend/app/src/a.scss" => "s", "frontend/app/src/new.ts" => "n")
        commit.("docs: last (#5)", "docs/x.md" => "x")
        yield Recurrence::Repo.new, fix, brought
      end
    end
  end

  def test_what_is_read_from_the_history
    in_a_repository do |repo, fix, brought|
      assert_equal({ PAGE => [[2], [2, 3]], "src/a.scss" => [[0, 1], [1]], "src/new.ts" => [[0, 1], [1]] }, repo.lines(fix))
      assert_equal ["feat: page (#3)", "feat: first (#1)"], repo.titles(fix).values
      assert_equal ["fix: page (#4)", "fix: api (#2)"], repo.fixes(fix)
      assert_equal "- api", Recurrence.fixes(repo.fixes(fix), "fix: page")
      sets = Recurrence.sets(repo, fix, four)
      page = "frontend/app/#{PAGE}"
      assert_equal [{ page => "a\nbad\nc\n" }, "a\ngood\nmore\nc\n", [page, "frontend/app/src/new.ts"]], [sets["before"], sets["after"][page], sets["now"].keys.sort]
      assert_equal [{ page => "a\nb\nc\n" }, { page => "a\nbad\nc\n" }], sets.values_at("past-before #{brought}", "past-after #{brought}")
      assert_equal({ "set" => "wrong 0", "path" => "src/app/x0.tsx", "code" => "WRONG0" }, Recurrence.texts(sets).find { |t| t["set"] == "wrong 0" })
    end
  end

  def test_the_script_writes_nothing_that_may_not_be_shown
    Dir.mktmpdir do |dir|
      run = lambda do |command, output|
        File.write("#{dir}/e.json", JSON.generate([{ "type" => "result", "structured_output" => output }]))
        out, status = Open3.capture2e("ruby", File.join(ROOT, ".github/harness/recurrence.rb"), command, "#{dir}/e.json", "#{dir}/out")
        assert status.success?, out
        out
      end
      weak = NOES.merge("abuse" => "はい")
      texts = [run.("examples", { "examples" => four("why" => "LEAK"), "weak_points" => weak }), run.("answer", answer("reason" => "LEAK", "weak_points" => weak))]
      assert_equal ["ok=false", "choice=stop"], texts.map { |t| t.lines.first.strip }
      assert_empty Dir["#{dir}/out/*"]
      refute_includes texts.join, "LEAK"
      assert_match(/\Aok=true$/, run.("examples", { "examples" => four, "weak_points" => NOES }))
      assert_match(/\Achoice=rule$/, run.("answer", answer))
      assert_equal %w[answer.json examples.json], Dir.children("#{dir}/out").sort
    end
  end

  def test_the_schemas
    schema = ->(name) { JSON.parse(File.read(File.join(ROOT, ".github/harness/#{name}.schema.json"))) }
    assert_equal answer.keys.sort, schema.("recurrence")["required"].sort
    assert_equal Recurrence::CHOICES.keys.sort, schema.("recurrence")["properties"]["choice"]["enum"].sort
    list = schema.("recurrence_examples")["properties"]["examples"]
    assert_equal [example(0).keys.sort, 4, 4], [list["items"]["required"].sort, *list.values_at("minItems", "maxItems")]
    %w[recurrence recurrence_examples].each { |n| assert_equal IssuePlan::UNFIXED, schema.(n)["properties"]["weak_points"]["required"] }
  end

  # Guards on the workflows.
  def jobs(name) = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/#{name}.yml")))["jobs"]

  def test_the_rule_runs_without_secrets_and_network
    steps = jobs("recurrence_attempt")["try"]["steps"]
    refute_match(/secrets\.|github\.token/, steps.to_s)
    run = steps.find { |s| s["id"] == "try" }["run"]
    assert_match(/docker run [^|]*--network none --read-only [^|]*--cap-drop ALL.*lint\/try\.mjs run/m, run)
    assert_equal 1, run.scan("try.mjs").size
    assert_equal({ "contents" => "read" }, YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/recurrence_attempt.yml")))["permissions"])
  end

  def test_the_jobs_with_claude_only_read
    [jobs("recurrence")["examples"], jobs("recurrence_attempt")["write"]].each do |job|
      with = job["steps"].find { |s| s["id"] == "claude" }["with"]
      assert_empty %w[Bash Edit Write NotebookEdit WebFetch WebSearch Task] - with["claude_args"][/--disallowedTools "([^"]+)"/, 1].split(",")
      refute_match(/npm |try\.mjs/, job["steps"].map { |s| s["run"] }.join)
      after = job["steps"].drop(job["steps"].index { |s| s["id"] == "claude" } + 1).map { |s| s["run"] }.join
      refute_includes after, "ruby .github/"
    end
  end

  # Without pipefail, tee hides that the script broke down.
  def test_a_script_that_breaks_down_fails_its_job
    [*jobs("recurrence").values, *jobs("recurrence_attempt").values].flat_map { |j| j["steps"].to_a }.map { |s| s["run"].to_s }.grep(/recurrence\.rb[^\n]*\| tee/).each { |run| assert_includes run, "set -o pipefail" }
  end

  def test_the_one_who_makes_the_rule_does_not_get_the_examples
    write = jobs("recurrence_attempt")["write"]["steps"]
    assert_equal ["input", "*-of-attempt-${{ inputs.before }}"], write.select { |s| s["uses"].to_s.start_with?("actions/download-artifact") }.map { |s| s["with"].values_at("name", "pattern").compact.first }
  end
end
