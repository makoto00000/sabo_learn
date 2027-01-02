# Labelled issues are investigated before anything is written: the script decides whether to go on,
# and a person answers what the issue leaves open.
require "minitest/autorun"
require "json"
require "yaml"
require "tempfile"
require_relative "../issue_plan"
require_relative "../error_issues"

class IssuePlanTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)

  def issue(changes = {})
    { "number" => 157, "title" => "t", "body" => "b", "state" => "open", "user" => { "login" => "owner" } }.merge(changes)
  end

  def pr(branch, fork: false) = { "headRefName" => branch, "isCrossRepository" => fork }

  def refusals(changes = {}, prs = []) = IssuePlan.refusals(issue(changes), prs, "owner")

  def plan(changes = {})
    { "title" => "使わない欄を消す", "problem" => "使わない欄が残り、読む人が迷う", "summary" => "欄を消す", "kind" => "動作を変えない整理", "questions" => [], "done_when" => ["欄がない"],
      "files" => ["frontend/app/a.tsx"], "not_doing" => [left("signup")], "weak_points" => { "permission" => "いいえ", "others_data" => "いいえ", "secrets" => "いいえ" } }.merge(changes)
  end

  def left(text, changes = {})
    { "text" => text, "file" => "", "weak_points" => { "permission" => "いいえ", "others_data" => "いいえ", "secrets" => "いいえ", "abuse" => "いいえ" } }.merge(changes)
  end

  def render(changes = {}) = IssuePlan.render(plan(changes), "https://run", ->(f) { f == "frontend/app/a.tsx" })

  def test_the_owners_open_issue_is_accepted
    assert_empty refusals
  end

  def test_issues_written_by_others_are_refused
    assert_match(/作者/, refusals({ "user" => { "login" => "someone" } }).join)
  end

  # What error_issues.rb files is written by a script, so it is accepted like the owner's.
  ERROR = { "app" => "api", "error_class" => "TypeError", "file" => "src/shop.ts", "line" => 9, "method" => "<anonymous>", "route" => "GET /api/v1/musics",
            "detail" => nil, "commit_sha" => nil, "count" => 2, "first_seen" => "2026-12-29T00:00:00Z", "last_seen" => "2026-12-29T01:00:00Z" }.freeze

  def found(changes = {})
    repo = Object.new
    def repo.permalink(file, line, _commit) = "https://github.com/a/b/blob/#{"a" * 40}/#{file}#L#{line}"
    title, body = ErrorIssues.render(ERROR, repo)
    { "title" => title, "body" => body, "user" => { "login" => "github-actions[bot]" }, "labels" => [{ "name" => "error-found" }] }.merge(changes)
  end

  def test_an_error_filed_by_the_script_is_accepted
    assert_empty refusals(found)
    refute_empty refusals(found("labels" => []))
    refute_empty refusals(found("user" => { "login" => "someone" }))
  end

  def test_the_error_is_read_from_the_issue
    assert_equal({ "class" => "TypeError", "method" => "<anonymous>", "path" => "api/src/shop.ts" }, IssuePlan.error(issue(found)))
    assert_nil IssuePlan.error(issue)
    assert_nil IssuePlan.error(issue(found("user" => { "login" => "owner" })))
    assert_match(/読み取れない/, refusals(found("body" => "b")).join)
  end

  # What screen_errors.rb found, as error_issues.rb files it
  def found_in_screen(changes = {})
    repo = Object.new
    def repo.permalink(file, line, _commit) = "https://github.com/a/b/blob/#{"a" * 40}/#{file}#L#{line}"
    error = ERROR.reject { |k, _| %w[method route].include?(k) }
                 .merge("app" => "screens", "file" => "src/app/page.tsx", "screen" => "/", "code" => "nothing.go(); // a: b", **changes)
    found("body" => ErrorIssues.render(error, repo)[1])
  end

  def test_the_error_of_a_screen_has_the_line_in_place_of_the_method
    assert_empty refusals(found_in_screen)
    assert_equal({ "class" => "TypeError", "code" => "nothing.go(); // a: b", "path" => "frontend/app/src/app/page.tsx" }, IssuePlan.error(issue(found_in_screen)))
  end

  # In a test React names no number and no line of ours, so no script can say that it is the same error.
  def test_an_error_inside_react_is_left_to_a_person
    react = found_in_screen("detail" => "Minified React error #130")
    assert_nil IssuePlan.error(issue(react))
    assert_match(/React/, refusals(react).join)
    refute_match(/読み取れない/, refusals(react).join)
    assert_empty refusals(found_in_screen("detail" => "Cannot read properties of null"))
  end

  # Only a bug fix has to come with a test that makes the error happen.
  def test_an_error_needs_a_bug_fix
    error = { "class" => "TypeError", "method" => "f", "path" => "api/src/shop.ts" }
    refute IssuePlan.go?(plan, error)
    assert_match(/エラー/, IssuePlan.stops(plan, error).join)
    assert IssuePlan.go?(plan("kind" => "不具合の修正"), error)
  end

  def test_the_error_goes_on_with_the_plan
    Tempfile.create("execution") do |f|
      f.write(JSON.generate([{ "type" => "result", "structured_output" => plan("kind" => "不具合の修正", "error" => { "class" => "made up" }) }]))
      f.close
      go = ->(*args) { JSON.parse(IO.popen(["ruby", File.join(ROOT, ".github/harness/issue_plan.rb"), "go", f.path, *args], &:read)) }
      assert_equal({ "class" => "TypeError" }, go.('{"class":"TypeError"}')["error"])
      assert_nil go.("")["error"]
    end
  end

  def test_closed_issues_and_pull_requests_are_refused
    refute_empty refusals({ "state" => "closed" })
    refute_empty refusals({ "pull_request" => {} })
  end

  def test_one_pull_request_per_issue_and_two_in_all
    refute_empty refusals({}, [pr("ai/issue-157")])
    assert_empty refusals({}, [pr("ai/issue-15"), pr("feature/x")])
    refute_empty refusals({}, [pr("ai/issue-1"), pr("ai/issue-2")])
  end

  # Anyone can name a branch in their fork.
  def test_pull_requests_from_forks_do_not_count
    assert_empty refusals({}, [pr("ai/issue-157", fork: true)])
  end

  def test_claude_gets_what_a_person_sees
    text = IssuePlan.issue_text(issue("title" => "題", "body" => "本文<!-- hidden -->\r\n続き"))
    assert_equal "# 題\n\n本文\n続き\n", text
    assert_equal "# t\n\n（本文なし）\n", IssuePlan.issue_text(issue("body" => nil))
  end

  def test_a_complete_plan_can_go_on
    assert_empty IssuePlan.stops(plan)
    assert_includes render, "計画がまとまった"
    assert_includes render, "欄がない"
  end

  def test_a_question_stops_it_and_says_how_to_answer
    text = render("questions" => [{ "question" => "使う予定はあるか", "why" => "消せるかが決まる" }])
    assert_includes text, "使う予定はあるか"
    assert_includes text, "本文に答えを書き足し"
    refute_includes text, "計画がまとまった"
  end

  def test_what_the_script_does_not_allow
    assert_match(/機能の追加/, IssuePlan.stops(plan("kind" => "機能の追加")).join)
    refute_empty IssuePlan.stops(plan("done_when" => []))
    refute_empty IssuePlan.stops(plan("files" => []))
    refute_empty IssuePlan.stops(plan("files" => (1..11).map { |n| "api/src/a#{n}.ts" }))
  end

  def test_files_that_decide_pass_or_fail_are_off_limits
    %w[.github/workflows/x.yml CLAUDE.md frontend/app/CLAUDE.md frontend/app/package.json frontend/app/package-lock.json frontend/app/.eslintrc.json
       frontend/app/vite.config.mts frontend/app/eslint.config.mjs frontend/app/lint/x.mjs frontend/app/eslint-suppressions.json frontend/app/__tests__/lint/x.test.ts frontend/app/__tests__/setup.ts frontend/app/__tests__/render.tsx frontend/app/tsconfig.json frontend/app/playwright.config.ts
       api/package.json api/tsconfig.json api/vitest.config.ts api/wrangler.jsonc api/wrangler.e2e.jsonc api/test/e2e-server.ts api/build.mjs api/migrations/0003_x.sql api/test/built.test.mjs ../x /etc/passwd a/../.github/x ./.github/x].each do |f|
      refute_empty IssuePlan.stops(plan("files" => [f])), f
    end
    %w[frontend/app/src/app/login/page.tsx frontend/app/__tests__/lp/page.test.tsx api/src/shop.ts api/test/shop.test.ts].each do |f|
      assert_empty IssuePlan.stops(plan("files" => [f])), f
    end
  end

  # Only these two have checks that can say whether a change works.
  def test_files_without_checks_are_refused
    %w[README.md docs/x.md docker-compose.yml frontend/Dockerfile frontend/app/e2e/lp.spec.ts contract/expected.json infra/api.tf].each { |f| refute_empty IssuePlan.stops(plan("files" => [f])), f }
  end

  def test_only_a_plan_without_questions_goes_on
    assert IssuePlan.go?(plan)
    refute IssuePlan.go?(nil)
    refute IssuePlan.go?(plan("questions" => [{ "question" => "a", "why" => "b" }]))
    refute IssuePlan.go?(plan("kind" => "機能の追加"))
    refute IssuePlan.go?(plan("weak_points" => plan["weak_points"].merge("secrets" => "分からない")))
  end

  # The comment is public.
  def assert_hidden(changes)
    text = render({ "summary" => "SECRET", "questions" => [{ "question" => "SECRET", "why" => "SECRET" }], "done_when" => ["SECRET"],
                    "not_doing" => [left("SECRET")], "kind" => "機能の追加" }.merge(changes))
    refute_includes text, "SECRET"
    refute_includes text, "機能の追加"
    assert_includes text, "手元"
  end

  # 2026-12-22: asked "does it mention a vulnerability", Claude said no about a text that did.
  def test_nothing_is_shown_unless_all_three_answers_are_no
    %w[permission others_data secrets].product(%w[はい 分からない]).each do |key, answer|
      assert_hidden("weak_points" => plan["weak_points"].merge(key => answer))
    end
  end

  def test_nothing_is_shown_when_the_plan_changes_how_login_is_checked
    %w[frontend/app/src/app/components/login/GoogleButton.tsx socket-server/server.js
       api/src/index.ts api/src/login.ts api/src/user.ts api/src/session.ts api/src/google.ts].each do |f|
      assert_hidden("files" => ["frontend/app/a.tsx", f])
    end
    refute_includes render("files" => ["frontend/app/src/app/login/page.tsx"]), "手元"
  end

  # What is left as it is stays a problem after the fix, so each item is judged on its own, with one more question.
  # The plan goes to the logs and the pull request, so a hidden item must not be in it either.
  # LEAK, not SECRET: that word alone hides an item.
  def assert_left_out(item)
    changed = plan("not_doing" => [left("OPEN"), item])
    assert IssuePlan.go?(changed)
    [IssuePlan.render(changed, "https://run", ->(_) { true }), IssuePlan.public(changed).to_s].each do |text|
      refute_includes text, "LEAK"
      assert_includes text, "OPEN"
    end
    assert_includes IssuePlan.render(changed, "https://run", ->(_) { true }), "書いていないもの"
    assert IssuePlan.public(changed)["hidden_not_doing"]
  end

  def test_an_item_left_out_is_hidden_unless_all_its_answers_are_no
    answers = left("x")["weak_points"]
    answers.keys.product(%w[はい 分からない]).each { |key, answer| assert_left_out(left("LEAK", "weak_points" => answers.merge(key => answer))) }
    [answers.reject { |k, _| k == "abuse" }, {}, nil].each { |few| assert_left_out(left("LEAK", "weak_points" => few)) }
    assert_left_out("LEAK")
  end

  def test_an_item_about_login_is_hidden_whatever_the_answers_are
    assert_left_out(left("LEAK", "file" => "api/src/user.ts"))
    assert_left_out(left("LEAK cookie"))
  end

  def test_nothing_is_said_when_no_item_is_hidden
    refute_includes render, "書いていないもの"
    assert_equal [["signup"], false], IssuePlan.public(plan).values_at("not_doing", "hidden_not_doing")
    refute_includes render("not_doing" => []), "今回はやらないこと"
  end

  # Runs the command as the workflow does.
  def test_the_go_command_prints_no_hidden_item
    Tempfile.create do |f|
      f.write(JSON.generate([{ "type" => "result", "structured_output" => plan("not_doing" => [left("LEAK", "weak_points" => {})]) }]))
      f.flush
      out = IO.popen(["ruby", File.join(ROOT, ".github/harness/issue_plan.rb"), "go", f.path, ""], &:read)
      assert_equal [[], true], JSON.parse(out).values_at("not_doing", "hidden_not_doing")
      refute_includes out, "LEAK"
    end
  end

  def test_the_schema_asks_what_the_script_reads
    schema = JSON.parse(File.read(File.join(ROOT, ".github/harness/issue_plan.schema.json")))["properties"]
    item = schema["not_doing"]["items"]
    assert_equal IssuePlan::QUESTIONS.sort, schema["weak_points"]["required"].sort
    assert_equal %w[file text weak_points], item["required"].sort
    assert_equal IssuePlan::UNFIXED.sort, item["properties"]["weak_points"]["required"].sort
  end

  def test_it_does_not_ask_for_answers_when_they_would_not_help
    text = render("kind" => "機能の追加", "questions" => [{ "question" => "どれにするか", "why" => "x" }])
    assert_includes text, "どれにするか"
    refute_includes text, "もう一度"
  end

  def test_no_result_is_a_failure
    assert_includes IssuePlan.render(nil, "https://run", ->(_) { true }), "https://run"
  end

  def test_the_text_cannot_notify_people
    refute_match(/@someone/, render("summary" => "@someone", "done_when" => ["@someone"], "files" => ["@someone"]))
  end

  def test_new_files_are_marked
    assert_match(/new\.ts.*新しいファイル/, render("files" => ["api/new.ts"]))
    refute_match(/a\.tsx.*新しいファイル/, render)
  end

  def test_the_result_is_read_from_the_execution_file
    log = [{ "type" => "assistant" }, { "type" => "result", "structured_output" => plan }]
    assert_equal plan, IssuePlan.structured(JSON.generate(log))
    assert_nil IssuePlan.structured(JSON.generate([{ "type" => "result", "subtype" => "error_max_turns" }]))
    assert_nil IssuePlan.structured("")
  end

  # Guards on the workflow.
  def wf = @wf ||= YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/issue_plan.yml")))
  def jobs = wf["jobs"]
  def claude = jobs["plan"]["steps"].find { |s| s["id"] == "claude" }

  def test_the_job_with_claude_can_only_read
    assert_equal({ "contents" => "read" }, jobs["plan"]["permissions"])
    refute jobs["plan"].to_s.include?("GH_TOKEN\"=>\"${{ secrets")
    denied = claude["with"]["claude_args"][/--disallowedTools\s+"([^"]+)"/, 1].split(",")
    %w[Bash Edit Write NotebookEdit WebFetch WebSearch Task].each { |t| assert_includes denied, t }
    assert_includes claude["with"]["settings"], "blockReadsOutsideWorkingDirectories"
  end

  def test_other_jobs_have_no_claude_token
    refute_includes jobs.reject { |k, _| k == "plan" || k.start_with?("attempt_") }.to_s, "CLAUDE_CODE_OAUTH_TOKEN"
  end

  # Logs of a public repository are public, and a step's env is printed there.
  def test_the_raw_result_never_goes_through_env_or_outputs
    refute_includes jobs.to_s, "structured_output"
  end

  # 2026-12-22: the first trial failed in Claude's step, and the run was still green.
  def test_a_failed_claude_step_fails_the_job_after_the_comment_is_made
    names = jobs["plan"]["steps"].map { |s| s["name"] }
    last = jobs["plan"]["steps"].last
    assert_equal "steps.claude.outcome == 'failure'", last["if"]
    assert_includes last["run"], "exit 1"
    assert_operator names.index("Render the comment"), :<, names.size - 1
  end

  def test_only_the_label_starts_it
    assert_equal ["labeled"], wf[true]["issues"]["types"]
    assert_includes jobs["check"]["if"], "github.event.label.name == 'ai-implement'"
  end
end
