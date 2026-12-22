# Waits for the CI of a Dependabot PR and writes how it ended, so Claude (no network) can read it:
#   .pr-context/ci.md            what each CI runs and its result
#   .pr-context/ci-logs/ID.log   the failed step's log, uncut
#   .pr-context/ci-results.json  the same results for the comment script
require "json"
require "yaml"
require "open3"
require "fileutils"
require_relative "pr_context"

module CiResults
  # This workflow itself, and the check of the body, which is skipped on Dependabot's pull requests.
  NOT_CI = %w[dependabot_pr_comment.yml found_issues_check.yml].freeze
  LABELS = { "success" => "成功", "failure" => "失敗", "cancelled" => "取り消し", "timed_out" => "時間切れ",
             "unfinished" => "まだ終わっていない", "missing" => "実行が見つからない" }.freeze

  module_function

  # runs: workflow_runs from GET /repos/{o}/{r}/actions/runs?head_sha=SHA
  # Returns {file => newest pull_request run, or nil when there is none}.
  def latest(runs, files)
    files.to_h do |f|
      mine = runs.select { |r| r["event"] == "pull_request" && File.basename(r["path"].to_s.split("@").first.to_s) == f }
      [f, mine.max_by { |r| r["created_at"] }]
    end
  end

  # A run that never appears (after `grace` seconds) is not worth the full `limit`.
  def wait(files, fetch:, clock:, sleeper:, limit:, grace: 60, interval: 15)
    start = clock.call
    loop do
      found = files.empty? ? {} : latest(fetch.call, files)
      elapsed = clock.call - start
      running = found.values.compact.any? { |r| r["status"] != "completed" }
      missing = found.value?(nil)
      return found unless (running && elapsed < limit) || (missing && elapsed < grace)

      sleeper.call(interval)
    end
  end

  # From the failed step's first line to its error; the whole log when that cannot be found.
  def failed_step_log(log)
    lines = log.lines.map { |l| l.sub(/^\uFEFF?\d{4}-\d\d-\d\dT[\d:.]+Z ?/, "").gsub(/\e\[[\d;]*m/, "") }
    stop = lines.index { |l| l.start_with?("##[error]Process completed") } || lines.rindex { |l| l.start_with?("##[error]") }
    start = stop && lines[0..stop].rindex { |l| l.start_with?("##[group]Run ") }
    kept = start ? lines[start..stop] : lines
    kept.reject { |l| l.start_with?("##[endgroup]") }.join
  end

  # expected: PrContext.ci_runs; jobs: {run id => jobs of a run that did not succeed}
  def results(expected, latest, jobs)
    expected.map do |ci|
      run = latest[ci[:file]]
      conclusion = run.nil? ? "missing" : (run["status"] == "completed" ? run["conclusion"] : "unfinished")
      { "name" => ci[:name], "conclusion" => conclusion, "url" => run && run["html_url"],
        "finished_at" => (run["updated_at"] if run && run["status"] == "completed"),
        "failed_jobs" => failed_jobs(run ? jobs.fetch(run["id"], []) : []) }
    end
  end

  # "Post ..." steps are the runner's cleanup, not CI.
  def failed_jobs(jobs)
    jobs.reject { |j| [nil, "success", "skipped"].include?(j["conclusion"]) }.map do |j|
      names = ->(c) { (j["steps"] || []).select { |s| s["conclusion"] == c }.map { |s| s["name"] } }
      { "id" => j["id"], "name" => j["name"], "failed" => names.call("failure"), "skipped" => names.call("skipped").grep_v(/\APost /) }
    end
  end

  def label(conclusion) = LABELS.fetch(conclusion, conclusion.to_s)

  def render(expected, results)
    return "このPRで走るCIはない。\n" if expected.empty?

    expected.zip(results).map do |ci, r|
      at = r["finished_at"] && "（#{r["finished_at"]} に終了）"
      lines = ["## #{ci[:name]}（.github/workflows/#{ci[:file]}）", "", "結果: #{label(r["conclusion"])}#{at}", ""]
      r["failed_jobs"].each do |j|
        lines << "- 落ちたジョブ: #{j["name"]}。落ちたステップ: #{j["failed"].join("、")}。ログ: `.pr-context/ci-logs/#{j["id"]}.log`"
        lines << "- 実行されなかったステップ: #{j["skipped"].join("、")}" unless j["skipped"].empty?
      end
      lines << "実行するコマンド:" << ""
      lines.concat(ci[:commands].map { |c| "- `#{c.gsub("\n", "; ")}`" })
      lines.join("\n") + "\n"
    end.join("\n")
  end

  def gh(*args)
    out, status = Open3.capture2("gh", "api", *args)
    status.success? ? out : nil
  end

  # Logs contain color codes; newer gh prints them only with the flag, older gh rejects it.
  def fetch_log(repo, job_id)
    path = "repos/#{repo}/actions/jobs/#{job_id}/logs"
    gh("--allow-escape-sequences", path) || gh(path)
  end

  def gh_json(path, key) = JSON.parse(gh(path) || "{}").fetch(key, [])
end

if $PROGRAM_NAME == __FILE__
  abort "usage: ci_results.rb WORKFLOWS_DIR BASE REPO OUT_DIR < pr.json" unless ARGV.size == 4
  dir, base, repo, out = ARGV
  pr = JSON.parse($stdin.read)
  workflows = Dir[File.join(dir, "*.y{a,}ml")].sort.to_h { |f| [File.basename(f), YAML.safe_load(File.read(f), aliases: true)] }
  workflows.reject! { |file, _| CiResults::NOT_CI.include?(file) }
  expected = PrContext.ci_runs(workflows, pr.fetch("files", []).map { |f| f["path"] }, base: base)

  latest = CiResults.wait(
    expected.map { |ci| ci[:file] },
    fetch: -> { CiResults.gh_json("repos/#{repo}/actions/runs?head_sha=#{pr.fetch("headRefOid")}&per_page=100", "workflow_runs") },
    clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, sleeper: ->(s) { sleep s },
    limit: ENV.fetch("CI_WAIT_SECONDS", "300").to_i
  )
  bad = latest.values.compact.select { |r| r["status"] == "completed" && r["conclusion"] != "success" }
  jobs = bad.to_h { |r| [r["id"], CiResults.gh_json("repos/#{repo}/actions/runs/#{r["id"]}/jobs?per_page=100", "jobs")] }
  results = CiResults.results(expected, latest, jobs)

  logs = File.join(out, "ci-logs")
  FileUtils.mkdir_p(logs)
  results.flat_map { |r| r["failed_jobs"] }.each do |j|
    log = CiResults.fetch_log(repo, j["id"])
    text = log ? CiResults.failed_step_log(log.dup.force_encoding("UTF-8").scrub) : "ログを取れなかった。\n"
    File.write(File.join(logs, "#{j["id"]}.log"), text)
  end
  File.write(File.join(out, "ci.md"), CiResults.render(expected, results))
  File.write(File.join(out, "ci-results.json"), JSON.generate(results))
  results.each { |r| puts "#{r["name"]}: #{r["conclusion"]}" }
end
