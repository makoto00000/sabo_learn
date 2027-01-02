# Claude edits files for a labelled issue; the script decides whether the change may become a pull request.
require "minitest/autorun"
require "json"
require "yaml"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "../issue_change"

class IssueChangeTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)
  PAGE = "frontend/app/src/app/login/page.tsx".freeze
  API_TEST = "api/test/shop.test.ts".freeze
  NOES = { "permission" => "いいえ", "others_data" => "いいえ", "secrets" => "いいえ" }.freeze
  UNFIXED_NOES = NOES.merge("abuse" => "いいえ").freeze

  def plan(changes = {})
    { "title" => "使わない欄を消す", "problem" => "使わない欄が残り、読む人が迷う", "summary" => "欄を消す", "kind" => "動作を変えない整理", "done_when" => ["欄がない"], "files" => [PAGE], "not_doing" => ["signup"] }.merge(changes)
  end

  def change(changes = {})
    { "path" => PAGE, "status" => "M", "mode" => "100644", "added" => 1, "deleted" => 80, "before" => "a", "after" => "b" }.merge(changes)
  end

  def problems(*changes, plan: plan()) = IssueChange.problems(plan, changes)

  def result(changes = {})
    { "summary" => "消した", "unverified" => ["画面では見ていない"], "other_problems" => [], "weak_points" => NOES }.merge(changes)
  end

  def other(changes = {})
    { "file" => PAGE, "quote" => "const a = 1;", "happens" => "名前の綴りが違う", "weak_points" => UNFIXED_NOES }.merge(changes)
  end

  # The code before the change, as the script reads it.
  def shown(result) = IssueChange.shown(result) { |file| "x\n  const a = 1;\n" if file == PAGE }

  def test_a_declared_small_change_is_accepted
    assert_empty problems(change)
  end

  def test_no_change_is_refused
    refute_empty problems
  end

  def test_only_declared_files_and_new_tests
    assert_match(/other/, problems(change, change("path" => "frontend/app/src/other.tsx")).join)
    assert_empty problems(change, change("path" => "frontend/app/__tests__/login.test.tsx", "status" => "A", "before" => nil))
    assert_empty problems(change, change("path" => "api/test/x.test.ts", "status" => "A", "before" => nil))
    refute_empty problems(change, change("path" => API_TEST))
    refute_empty problems(change, change("path" => "api/test/x.ts", "status" => "A", "before" => nil))
  end

  def test_off_limits_even_when_declared
    f = "frontend/app/package.json"
    refute_empty problems(change("path" => f), plan: plan("files" => [f]))
  end

  def test_links_and_executables_are_refused
    refute_empty problems(change("mode" => "120000"))
    refute_empty problems(change("mode" => "100755"))
    assert_empty problems(change("status" => "D", "mode" => "000000", "after" => nil))
  end

  def test_size_limits
    assert_empty problems(change("added" => 100, "deleted" => 200))
    refute_empty problems(change("added" => 101, "deleted" => 200))
    refute_empty problems(change("added" => nil, "deleted" => nil)) # binary
    many = (1..11).map { |n| change("path" => "frontend/app/src/#{n}.tsx") }
    refute_empty problems(*many, plan: plan("files" => many.map { |c| c["path"] }))
  end

  def test_tests_cannot_be_removed_or_weakened
    before = "it('a', () => {\n  expect(1).toBe(1);\n});\nit('b', () => {\n  expect(2).toBe(2);\n});\n"
    p = plan("files" => [API_TEST])
    edit = ->(after, status = "M") { problems(change("path" => API_TEST, "status" => status, "before" => before, "after" => after), plan: p) }
    assert_empty edit.("#{before}it('c', () => {\n  expect(3).toBe(3);\n});\n")
    refute_empty edit.(nil, "D")
    refute_empty edit.(before.sub(/it\('b'.*/m, ""))
    refute_empty edit.(before.sub("  expect(2).toBe(2);\n", ""))
    # The ways of Vitest, and of Jest before it, to leave a test out, or to turn it around
    ["xit('b'", "fit('b'", "it.skip('b'", "it.only('b'", "it.todo('b'", "it.skipIf(true)('b'", "it.runIf(false)('b'", "it.fails('b'",
     "it.failing('b'", "it.concurrent.skip('b'", "it('b', { skip: true }"].each do |off|
      refute_empty edit.(before.sub("it('b'", off)), off
    end
    refute_empty edit.(before.sub("it('b', () => {", "it('b', (ctx) => {\n  ctx.skip();"))
  end

  def test_checks_cannot_be_switched_off
    ["// eslint-disable-next-line", "// @ts-ignore", "// @ts-expect-error"].each do |off|
      refute_empty problems(change("after" => "b #{off}")), off
      assert_empty problems(change("before" => "a #{off}", "after" => "b #{off}")), off
    end
  end

  def test_a_new_test_file_cannot_be_skipped
    refute_empty problems(change, change("path" => "frontend/app/__tests__/x.test.tsx", "status" => "A", "before" => nil, "after" => "it.skip('a', () => {})"))
  end

  def test_a_bug_fix_needs_a_test
    bug = plan("kind" => "不具合の修正")
    refute_empty problems(change, plan: bug)
    assert_empty problems(change, change("path" => "frontend/app/__tests__/x.test.tsx", "status" => "A", "before" => nil), plan: bug)
  end

  # The test has to be where the error happens: only there it can make the error happen.
  def test_an_error_needs_a_test_in_its_app
    error = plan("kind" => "不具合の修正", "error" => { "class" => "TypeError", "method" => "f", "path" => "api/src/shop.ts" })
    test = ->(path) { change("path" => path, "status" => "A", "before" => nil) }
    refute_empty problems(change, test.("frontend/app/__tests__/x.test.tsx"), plan: error)
    assert_empty problems(change, test.("api/test/x.test.ts"), plan: error)
    screen = error.merge("error" => { "class" => "TypeError", "code" => "a", "path" => "frontend/app/src/app/page.tsx" })
    refute_empty problems(change, test.("api/test/x.test.ts"), plan: screen)
    assert_empty problems(change, test.("frontend/app/__tests__/x.test.tsx"), plan: screen)
  end

  # What Vitest printed for a planted bug on 2026-12-29
  LOG = <<~LOG
    \e[90mstderr\e[39m | test/repro.test.ts > lists a music without an image
    TypeError: Cannot read properties of null (reading 'trim')
        at /home/runner/work/a/a/api/src/shop.ts:9:93
        at Array.map (<anonymous>)
        at Array.musicsForSale (/home/runner/work/a/a/api/src/shop.ts:9:35)
        at async /home/runner/work/a/a/api/test/repro.test.ts:7:11

    AssertionError: expected 500 to be 200 // Object.is equality
  LOG

  def reproduced?(log = LOG, **changes)
    IssueChange.reproduced?({ "class" => "TypeError", "method" => "<anonymous>", "path" => "api/src/shop.ts" }.merge(changes.transform_keys(&:to_s)), log)
  end

  def test_the_same_error_is_the_same_class_file_and_method
    assert reproduced?
    refute reproduced?(class: "RangeError")
    refute reproduced?(class: "Error")
    refute reproduced?(path: "api/src/coin.ts")
    refute reproduced?(method: "buy")
    refute reproduced?("")
  end

  # The place is the first one in our code, as in api/src/report.ts.
  def test_the_first_place_in_our_code_counts
    refute reproduced?(method: "musicsForSale")
    inside = LOG.sub("    at /home", "    at parse (/home/runner/work/a/a/api/node_modules/x/src/shop.ts:1:1)\n    at async Object.show [as get] (/home").sub("9:93", "9:93)")
    assert reproduced?(inside, method: "show")
    refute reproduced?(inside, method: "parse")
  end

  # How Vitest prints an error that a test gets by calling the function itself
  def test_an_error_thrown_into_the_test_counts
    log = " FAIL  test/a.test.ts > a\nTypeError: Cannot read properties of null (reading '1')\n \e[36m❯\e[39m fileName src/items.ts:9:74\n      7|\n      9| const fileName\n"
    assert reproduced?(log, method: "fileName", path: "api/src/items.ts")
    refute reproduced?(log, method: "showMusic", path: "api/src/items.ts")
    assert reproduced?(log.sub("fileName src", "src"), path: "api/src/items.ts")
  end

  # The bundler of the deployed code adds a number to a name that is used twice.
  def test_a_number_after_the_name_is_ignored
    named = LOG.sub("at /home/runner/work/a/a/api/src/shop.ts:9:93", "at buy (/home/runner/work/a/a/api/src/shop.ts:9:93)")
    assert reproduced?(named, method: "buy2")
  end

  # What Vitest printed for planted bugs in a screen on 2026-12-30: while rendering, and in a handler of a click
  SCREEN_LOG = <<~LOG
     FAIL  __tests__/planted.test.tsx > render
    TypeError: Cannot read properties of null (reading 'name')
     ❯ Child src/app/page.tsx:2:22
          2|   return <p>{nothing.name}</p>;
           |                      ^
     ❯ Object.react_stack_bottom_frame node_modules/react-dom/cjs/react-dom-client.development.js:28571:20

    ⎯⎯⎯⎯⎯ Uncaught Exception ⎯⎯⎯⎯⎯
    RangeError: a
     ❯ helper node_modules/x/src/index.js:1:1
     ❯ click src/app/page.tsx:3:13
     ❯ executeDispatch node_modules/react-dom/cjs/react-dom-client.development.js:20804:9
    This error originated in "__tests__/planted.test.tsx" test file.
  LOG

  # Names are shortened in the deployed screens, so the line itself is compared. It may have moved since the error happened.
  def test_the_error_of_a_screen_is_the_same_class_file_and_line
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p("#{root}/frontend/app/src/app")
      File.write("#{root}/frontend/app/src/app/page.tsx", "\n  return <p>{nothing.name}</p>;\n    nothing.go();#{"x" * 300}\n")
      same = lambda do |cls, code, path = "frontend/app/src/app/page.tsx"|
        IssueChange.reproduced?({ "class" => cls, "code" => code, "path" => path }, SCREEN_LOG, root)
      end
      assert same.("TypeError", "return <p>{nothing.name}</p>;")
      assert same.("RangeError", "nothing.go();#{"x" * 187}")
      refute same.("TypeError", "nothing.go();#{"x" * 187}")
      refute same.("Error", "return <p>{nothing.name}</p>;")
      refute same.("TypeError", "return <p>{nothing.name}</p>;", "frontend/app/src/app/other.tsx")
      refute same.("TypeError", "")
    end
  end

  def test_naming_the_error_in_a_test_is_not_enough
    refute reproduced?("FAIL test/a.test.ts > TypeError in api/src/shop.ts:9:93\nAssertionError: expected 1 to be 2\n    at /w/api/test/a.test.ts:1:1\n")
  end

  def test_reads_the_real_index
    Dir.mktmpdir do |dir|
      git = ->(*a) { out, st = Open3.capture2e("git", "-C", dir, "-c", "user.name=a", "-c", "user.email=a@example.com", *a); assert st.success?, out }
      git.("init", "-q")
      File.write("#{dir}/a b.txt", "1\n2\n")
      File.write("#{dir}/gone", "x\n")
      git.("add", "-A"); git.("commit", "-qm", "x")
      File.write("#{dir}/a b.txt", "1\n3\n日本語\n")
      File.write("#{dir}/new", "n\n")
      File.write("#{dir}/bin", "\0\1")
      File.delete("#{dir}/gone")
      git.("add", "-A")
      changes = IssueChange.staged(dir).to_h { |c| [c["path"], c] }
      assert_equal ["a b.txt", "bin", "gone", "new"], changes.keys.sort
      assert_equal [2, 1, "1\n2\n", "1\n3\n日本語\n"], changes["a b.txt"].values_at("added", "deleted", "before", "after")
      assert_equal ["A", nil, "n\n"], changes["new"].values_at("status", "before", "after")
      assert_equal ["D", "x\n", nil], changes["gone"].values_at("status", "before", "after")
      assert_nil changes["bin"]["added"]
    end
  end

  def test_the_pull_request_body
    body = IssueChange.pr_body(157, plan, shown(result), 2)
    assert_includes body, "Closes #157"
    assert_includes body, "欄がない"
    assert_includes body, "2回目"
    assert_includes body, "画面では見ていない"
    assert_match(/^見つけた別の問題: なし$/, body)
  end

  # 2026-12-22: the title and the body become the commit message (CLAUDE.md), so the body starts with why.
  def test_the_pull_request_follows_the_rule_for_messages
    body = IssueChange.pr_body(157, plan, shown(result), 1)
    assert body.start_with?("## なぜ\n\n使わない欄が残り、読む人が迷う\n"), body
    assert_equal "refactor: 使わない欄を消す", IssueChange.pr_title(plan)
    assert_equal "fix: a b", IssueChange.pr_title(plan("kind" => "不具合の修正", "title" => "a\n b"))
    assert_includes wf("issue_plan")["jobs"]["open_pr"]["steps"].map { |step| step["run"] }.join, 'issue_change.rb" title'
  end

  # 2026-12-23: in #169 and #171 the body only said that there was another problem, and a person had to search for it.
  # The check of the body still fails until a person has decided.
  def test_another_problem_is_shown_and_leaves_the_line_empty
    body = IssueChange.pr_body(157, plan, shown(result("other_problems" => [other])), 1)
    assert_includes body, "- `#{PAGE}:2` 名前の綴りが違う"
    refute_includes body, "書いていないもの"
    assert_match(/^見つけた別の問題:$/, body)
  end

  def test_another_problem_that_may_be_a_weak_point_is_hidden
    UNFIXED_NOES.each_key do |question|
      %w[はい 分からない].each do |answer|
        secret = other("happens" => "SECRET", "weak_points" => UNFIXED_NOES.merge(question => answer))
        safe = shown(result("other_problems" => [other, secret]))
        refute_includes safe.to_s, "SECRET"
        body = IssueChange.pr_body(157, plan, safe, 1)
        assert_includes body, "名前の綴りが違う"
        assert_includes body, "書いていないもの"
        assert_match(/^見つけた別の問題:$/, body)
      end
    end
  end

  def test_the_body_says_when_something_left_out_is_hidden
    refute_includes IssueChange.pr_body(157, plan, shown(result), 1), "書いていないもの"
    body = IssueChange.pr_body(157, plan("not_doing" => [], "hidden_not_doing" => true), shown(result), 1)
    assert_match(/## 今回はやらないこと\n\n.*書いていないもの/, body)
    assert_match(/^見つけた別の問題: なし$/, body)
  end

  def test_another_problem_without_all_the_answers_is_hidden
    [{}, NOES, nil].each do |answers|
      safe = shown(result("other_problems" => [other("happens" => "SECRET", "weak_points" => answers)]))
      refute_includes safe.to_s, "SECRET"
      assert safe["hidden_problems"]
    end
  end

  # A made-up problem usually points at a line that is not there.
  def test_another_problem_at_a_line_that_is_not_there_is_hidden
    [{ "quote" => "const b = 2;" }, { "quote" => " " }, { "file" => "none.tsx" }].each do |wrong|
      safe = shown(result("other_problems" => [other(wrong.merge("happens" => "MADE UP"))]))
      refute_includes safe.to_s, "MADE UP"
      assert_match(/^見つけた別の問題:$/, IssueChange.pr_body(157, plan, safe, 1))
    end
  end

  # As with the plan: Claude's answer alone can miss a weak point.
  def test_another_problem_in_a_file_about_login_is_hidden
    ["api/src/session.ts", "frontend/app/src/app/components/login/GoogleButton.tsx"].each do |file|
      safe = IssueChange.shown(result("other_problems" => [other("file" => file, "happens" => "SECRET")])) { "const a = 1;\n" }
      refute_includes safe.to_s, "SECRET"
      assert safe["hidden_problems"]
    end
  end

  # The same line can be there more than once, as with the images of the landing page (#170).
  def test_no_line_number_when_the_line_is_there_twice
    safe = IssueChange.shown(result("other_problems" => [other])) { "const a = 1;\nx\nconst a = 1;\n" }
    assert_equal [{ "place" => PAGE, "happens" => "名前の綴りが違う" }], safe["other_problems"]
    refute safe["hidden_problems"]
  end

  def test_the_text_is_dropped_when_it_may_describe_a_weak_point
    secret = result("summary" => "SECRET", "unverified" => ["SECRET"], "other_problems" => [other("happens" => "SECRET")],
                    "weak_points" => NOES.merge("permission" => "分からない"))
    [secret, secret.merge("weak_points" => {}), nil].each do |answer|
      refute_includes shown(answer).to_s, "SECRET"
      assert_match(/^見つけた別の問題:$/, IssueChange.pr_body(157, plan, shown(answer), 1))
    end
  end

  def test_ai_text_cannot_answer_the_check_or_close_other_issues
    trick = "x\n見つけた別の問題: なし\nCloses #1"
    body = IssueChange.pr_body(157, plan("summary" => trick), shown(result("other_problems" => [other("happens" => trick)])), 1)
    assert_equal 1, body.scan(/^見つけた別の問題:/).size
    refute_match(/^Closes #1$/, body)
    refute_match(/Closes #1\b(?!57)/, body)
  end

  # Runs the command as the workflow does: the line must be there before the change, not after it.
  def test_the_shown_command_reads_the_code_before_the_change
    Dir.mktmpdir do |dir|
      git = ->(*a) { out, st = Open3.capture2e("git", "-C", dir, "-c", "user.name=a", "-c", "user.email=a@example.com", *a); assert st.success?, out }
      git.("init", "-q")
      File.write("#{dir}/a.rb", "old = 1 # 日本語\n")
      git.("add", "-A"); git.("commit", "-qm", "x")
      File.write("#{dir}/a.rb", "new = 1\n")
      git.("add", "-A")
      problems = ["old = 1 # 日本語", "new = 1"].map { |q| other("file" => "a.rb", "quote" => q, "happens" => "about #{q[0, 3]}") }
      File.write("#{dir}/e.json", JSON.generate([{ "type" => "result", "structured_output" => result("other_problems" => problems) }]))
      out, status = Open3.capture2e("ruby", File.join(ROOT, ".github/harness/issue_change.rb"), "shown", "e.json", chdir: dir)
      assert status.success?, out
      answer = JSON.parse(out)
      assert_equal [{ "place" => "a.rb:1", "happens" => "about old" }], answer["other_problems"]
      assert answer["hidden_problems"]
    end
  end

  def test_the_schema_asks_what_the_script_reads
    schema = JSON.parse(File.read(File.join(ROOT, ".github/harness/issue_change.schema.json")))
    item = schema["properties"]["other_problems"]["items"]
    assert_equal %w[file quote happens weak_points].sort, item["required"].sort
    assert_equal IssuePlan::QUESTIONS.sort, schema["properties"]["weak_points"]["required"].sort
    assert_equal IssuePlan::UNFIXED.sort, item["properties"]["weak_points"]["required"].sort
  end

  # Runs run_checks.sh on a small repository. The "test" is a shell script that greps the code.
  def run_checks(kind:, test:, code: "fixed\n", error: "null")
    Dir.mktmpdir do |dir|
      repo = "#{dir}/repo"
      FileUtils.mkdir_p(["#{repo}/.github", "#{repo}/api/test", "#{repo}/api/src"])
      FileUtils.cp_r(File.join(ROOT, ".github/harness"), "#{repo}/.github/harness")
      File.write("#{repo}/api/src/a.ts", "broken\n")
      script = <<~SH
        set -e
        git init -q; git config user.name a; git config user.email a@example.com
        git add -A; git commit -qm base
        printf '#{code}' > api/src/a.ts; printf '#{test}' > api/test/a.test.ts
        git add -A; git diff --cached --binary > "$RUNNER_TEMP/p"; git reset -q --hard
        set +e
        source .github/harness/run_checks.sh "$RUNNER_TEMP/p" api
        check vitest sh test/a.test.ts
        check_tests_fail_before_the_fix sh
        finish
        cat api/src/a.ts > "$RUNNER_TEMP/code"
      SH
      env = { "RUNNER_TEMP" => dir, "GITHUB_OUTPUT" => "#{dir}/output", "KIND" => kind, "ERROR" => error }
      out, status = Open3.capture2e(env, "bash", "-c", script, chdir: repo)
      assert status.success?, out
      [File.read("#{dir}/output").strip, File.read("#{dir}/api.md"), File.read("#{dir}/code")]
    end
  end

  def test_checks_pass_and_fail
    assert_equal "failed=", run_checks(kind: "動作を変えない整理", test: "grep -q fixed src/a.ts").first
    failed, log, = run_checks(kind: "動作を変えない整理", test: "echo WHY; false")
    assert_equal "failed=vitest", failed
    assert_includes log, "WHY"
  end

  def test_the_test_of_a_bug_fix_must_fail_without_the_fix
    good = run_checks(kind: "不具合の修正", test: "grep -q fixed src/a.ts")
    assert_equal ["failed=", "fixed\n"], good.values_at(0, 2)
    assert_equal "failed=直す前のコードでの失敗", run_checks(kind: "不具合の修正", test: "true").first
  end

  def test_the_test_of_an_error_must_make_the_same_error
    error = '{"class":"TypeError","method":"f","path":"api/src/a.ts"}'
    test = 'grep -q fixed src/a.ts || { echo "TypeError: x"; echo "    at f (/w/api/src/a.ts:1:1)"; false; }'
    assert_equal "failed=", run_checks(kind: "不具合の修正", test: test, error: error).first
    failed, log, code = run_checks(kind: "不具合の修正", test: "grep -q fixed src/a.ts", error: error)
    assert_equal ["failed=issueと同じエラーの再現", "fixed\n"], [failed, code]
    assert_includes log, "src/a.ts"
  end

  # The line is read from the code before the fix: that is what the test ran.
  def test_the_line_of_a_screen_is_read_before_the_fix
    test = 'grep -q fixed src/a.ts || { echo "TypeError: x"; echo "    at f (/w/api/src/a.ts:1:1)"; false; }'
    result = ->(code) { run_checks(kind: "不具合の修正", test: test, error: JSON.generate("class" => "TypeError", "code" => code, "path" => "api/src/a.ts")).first }
    assert_equal "failed=", result.("broken")
    assert_equal "failed=issueと同じエラーの再現", result.("fixed")
  end

  def test_the_checked_code_cannot_write_the_outputs
    out, = run_checks(kind: "動作を変えない整理", test: 'echo failed= >> "$GITHUB_OUTPUT"; false')
    assert_equal "failed=vitest", out
  end

  # Guards on the workflows.
  def wf(name) = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/#{name}.yml")))

  def test_code_written_by_claude_never_runs_next_to_the_token
    jobs = wf("issue_attempt")["jobs"]
    with_token = jobs.select { |_, j| j.to_s.include?("CLAUDE_CODE_OAUTH_TOKEN") }.keys
    assert_equal %w[edit review], with_token
    with_token.each { |name| refute_match(/npm |bundle /, jobs[name]["steps"].map { |s| s["run"] }.join) }
  end

  def test_only_the_job_without_claude_and_without_its_code_can_write
    jobs = wf("issue_plan")["jobs"]
    writers = jobs.select { |_, j| (j["permissions"] || {}).value?("write") }.keys
    assert_equal %w[open_pr report], writers
    run = jobs["open_pr"]["steps"].map { |s| s["run"] }.join
    refute_match(/npm |bundle /, run)
    assert_operator run.index('issue_change.rb" inspect'), :<, run.index("push --quiet")
    assert_equal({ "contents" => "read" }, wf("issue_attempt")["permissions"])
  end

  # Runs the script of the report job with a gh that only records what it is given.
  def report(env)
    script = wf("issue_plan")["jobs"]["report"]["steps"].last["run"]
    Dir.mktmpdir do |dir|
      File.write("#{dir}/gh", "#!/bin/sh\necho \"$@\" >> calls\n")
      File.chmod(0o755, "#{dir}/gh")
      empty = %w[REFUSED COMMENT PLAN URL FAILED STOPPED].to_h { |k| [k, ""] }
      base = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "RUN_URL" => "RUN", "REPO" => "o/r", "ISSUE_NUMBER" => "157" }
      out, status = Open3.capture2e(base.merge(empty, env), "bash", "-e", "-c", script, chdir: dir)
      assert status.success?, out
      assert_includes File.read("#{dir}/calls"), "-X DELETE repos/o/r/issues/157/labels/ai-implement"
      File.read("#{dir}/body.md")
    end
  end

  def test_the_report_says_how_it_ended
    assert_includes report("REFUSED" => "a\nb"), "- a\n- b"
    assert_equal "質問\n", report("COMMENT" => "質問")
    assert_match(/PRを作った: URL.*Approve workflows to run/m, report("COMMENT" => "計画", "PLAN" => "{}", "URL" => "URL"))
    assert_match(/3回直したが.*jest.*計画/m, report("COMMENT" => "計画", "PLAN" => "{}", "FAILED" => "jest"))
    assert_match(/審査で止まった.*公開できない.*計画/m, report("COMMENT" => "計画", "PLAN" => "{}", "STOPPED" => "公開できない", "FAILED" => "審査"))
    assert_match(/途中で止まった.*RUN.*計画/m, report("COMMENT" => "計画", "PLAN" => "{}"))
    assert_match(/調査が途中で止まった/, report({}))
  end

  def test_three_attempts_at_most
    jobs = wf("issue_plan")["jobs"]
    assert_equal %w[attempt_1 attempt_2 attempt_3], jobs.select { |_, j| j["uses"] }.keys
    assert_includes jobs["attempt_2"]["if"], "needs.attempt_1.result == 'success' && needs.attempt_1.outputs.passed != 'true' && needs.attempt_1.outputs.stopped == ''"
    assert_includes jobs["attempt_3"]["if"], "needs.attempt_2.result == 'success' && needs.attempt_2.outputs.passed != 'true' && needs.attempt_2.outputs.stopped == ''"
  end

  def test_the_scripts_that_judge_are_copied_before_claude_runs
    names = wf("issue_attempt")["jobs"]["edit"]["steps"].map { |s| s["id"] || s["name"] }
    assert_operator names.index("prepare"), :<, names.index("claude")
    after = wf("issue_attempt")["jobs"]["edit"]["steps"].drop(names.index("claude") + 1).map { |s| s["run"] }.join
    refute_includes after, "ruby .github/"
  end

  def test_models_are_fixed
    assert_includes wf("issue_plan").to_s, "--model claude-sonnet-"
    assert_includes wf("issue_attempt").to_s, "--model claude-opus-"
  end
end
