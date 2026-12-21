# 2026-12-21: on #129 Claude asked a person to run `npm test`, which CI had already passed.
# Claude only knew which CI runs, not how it ended. The workflow now waits for CI and passes the results.
require "minitest/autorun"
require "tmpdir"
require_relative "../ci_results"

class CiResultsTest < Minitest::Test
  CI = [{ name: "Frontend Test", file: "frontend_test.yml", commands: ["npm test"] }].freeze

  def run_of(id: 1, file: "frontend_test.yml", status: "completed", conclusion: "success", at: "2026-12-18T01:00:00Z", event: "pull_request")
    { "id" => id, "path" => ".github/workflows/#{file}", "status" => status, "conclusion" => conclusion, "event" => event,
      "created_at" => at, "updated_at" => at, "html_url" => "https://example/runs/#{id}" }
  end

  def test_latest_takes_the_newest_pull_request_run_of_each_expected_workflow
    runs = [run_of(id: 1), run_of(id: 2, at: "2026-12-18T02:00:00Z"), run_of(id: 3, at: "2026-12-18T03:00:00Z", event: "push"),
            run_of(id: 4, file: "other.yml")]
    latest = CiResults.latest(runs, ["frontend_test.yml", "backend_test.yml"])
    assert_equal 2, latest["frontend_test.yml"]["id"]
    assert_nil latest.fetch("backend_test.yml")
    assert_equal 2, latest.size
  end

  # Returns [final result, seconds slept].
  def wait_with(replies, files: ["frontend_test.yml"])
    now = 0
    fetch = -> { replies.size > 1 ? replies.shift : replies.first }
    result = CiResults.wait(files, fetch: fetch, clock: -> { now }, sleeper: ->(s) { now += s }, limit: 300, grace: 60, interval: 15)
    [result, now]
  end

  def test_wait_returns_at_once_when_ci_has_finished
    latest, slept = wait_with([[run_of]])
    assert_equal "success", latest["frontend_test.yml"]["conclusion"]
    assert_equal 0, slept
  end

  def test_wait_polls_until_ci_finishes
    running = run_of(status: "in_progress", conclusion: nil)
    latest, slept = wait_with([[running], [running], [run_of(conclusion: "failure")]])
    assert_equal "failure", latest["frontend_test.yml"]["conclusion"]
    assert_equal 30, slept
  end

  def test_wait_gives_up_at_the_limit
    latest, slept = wait_with([[run_of(status: "in_progress", conclusion: nil)]])
    assert_equal "in_progress", latest["frontend_test.yml"]["status"]
    assert_equal 300, slept
  end

  def test_wait_does_not_wait_long_for_a_run_that_never_appears
    latest, slept = wait_with([[]])
    assert_nil latest["frontend_test.yml"]
    assert_equal 60, slept
  end

  def test_wait_without_expected_ci_does_not_wait
    assert_equal [{}, 0], wait_with([[]], files: [])
  end

  LOG = <<~LOG.freeze
    2026-12-20T22:36:51.1667750Z ##[group]Run cd backend
    2026-12-20T22:36:51.1667760Z \e[36;1mbin/rails db:migrate\e[0m
    2026-12-20T22:36:54.5777370Z == migrated ==
    2026-12-20T22:36:54.6439155Z ##[group]Run cd backend
    2026-12-20T22:36:54.6439382Z \e[36;1mbundle exec rubocop\e[0m
    2026-12-20T22:36:55.2139339Z Use config YAML file path instead of project root directory.
    2026-12-20T22:36:55.2234498Z ##[error]Process completed with exit code 2.
    2026-12-20T22:36:55.2288646Z ##[group]Run actions/upload-artifact@v4
    2026-12-20T22:36:55.2288824Z with:
  LOG

  def test_failed_step_log_keeps_only_the_failed_step_and_strips_noise
    assert_equal <<~TEXT, CiResults.failed_step_log(LOG)
      ##[group]Run cd backend
      bundle exec rubocop
      Use config YAML file path instead of project root directory.
      ##[error]Process completed with exit code 2.
    TEXT
  end

  def test_failed_step_log_keeps_everything_when_no_step_is_found
    assert_equal "something odd\n", CiResults.failed_step_log("2026-12-20T22:36:51.1667750Z something odd\n")
  end

  JOBS = { 1 => [{ "id" => 7, "name" => "test", "conclusion" => "failure",
                   "steps" => [{ "name" => "Lint", "conclusion" => "failure" }, { "name" => "Unit test", "conclusion" => "skipped" },
                                { "name" => "Post Run actions/setup-node@v4", "conclusion" => "skipped" }] }] }.freeze

  def test_results_hold_the_outcome_and_the_failed_and_skipped_steps
    latest = { "frontend_test.yml" => run_of(conclusion: "failure") }
    r = CiResults.results(CI, latest, JOBS)[0]
    assert_equal "failure", r["conclusion"]
    assert_equal "https://example/runs/1", r["url"]
    assert_equal [{ "id" => 7, "name" => "test", "failed" => ["Lint"], "skipped" => ["Unit test"] }], r["failed_jobs"]
  end

  def test_results_mark_unfinished_and_missing_runs
    latest = { "frontend_test.yml" => run_of(status: "in_progress", conclusion: nil) }
    assert_equal "unfinished", CiResults.results(CI, latest, {})[0]["conclusion"]
    assert_equal "missing", CiResults.results(CI, { "frontend_test.yml" => nil }, {})[0]["conclusion"]
  end

  def test_render_tells_claude_the_result_the_commands_and_where_the_log_is
    latest = { "frontend_test.yml" => run_of(conclusion: "failure") }
    out = CiResults.render(CI, CiResults.results(CI, latest, JOBS))
    assert_includes out, "結果: 失敗"
    assert_includes out, "`npm test`"
    assert_includes out, "落ちたステップ: Lint"
    assert_includes out, "実行されなかったステップ: Unit test"
    assert_includes out, ".pr-context/ci-logs/7.log"
  end

  def test_render_says_when_the_result_is_unknown
    latest = { "frontend_test.yml" => nil }
    assert_includes CiResults.render(CI, CiResults.results(CI, latest, {})), "結果: 実行が見つからない"
    assert_includes CiResults.render([], []), "走るCIはない"
  end

  # 2026-12-21: the runner's gh refuses to print logs (they contain color codes) without
  # --allow-escape-sequences, and older versions do not know that flag.
  NEW_GH = %q{case "$*" in *--allow-escape-sequences*) printf 'log body' ;; *) exit 1 ;; esac}
  OLD_GH = %q{case "$*" in *--allow-escape-sequences*) exit 1 ;; *) printf 'log body' ;; esac}

  def with_gh(script)
    old = ENV.fetch("PATH")
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "gh"), "#!/bin/sh\n#{script}\n")
      File.chmod(0o755, File.join(dir, "gh"))
      ENV["PATH"] = "#{dir}:#{old}"
      yield
    end
  ensure
    ENV["PATH"] = old
  end

  def test_fetch_log_works_with_new_and_old_gh
    with_gh(NEW_GH) { assert_equal "log body", CiResults.fetch_log("o/r", 7) }
    with_gh(OLD_GH) { assert_equal "log body", CiResults.fetch_log("o/r", 7) }
    with_gh("exit 1") { assert_nil CiResults.fetch_log("o/r", 7) }
  end
end
