# Has the AI work on an error that error_issues.rb filed, without waiting for a person (.github/workflows/error_issues.yml):
#   auto_start.rb            says which issue it would start
#   auto_start.rb --post     starts it, when the variable AI_AUTO_START is "true"
# No AI takes part in the choice. A person still merges what comes out.
require "json"
require "time"
require_relative "error_issues"

module AutoStart
  # An issue is started once. After that, a person puts ai-implement on it.
  LABEL = "ai-started".freeze
  WORKFLOW = "issue_plan.yml".freeze
  # Each start uses the same allowance as the owner's own Claude Code.
  MAX_PER_DAY = 3

  module_function

  # The number of the issue to start, or nil, and why the ones before it were skipped.
  # started: how often the AI was started in the last day. The block gives the lines of a file, or nil.
  def pick(issues, prs, owner, started)
    skipped = {}
    waiting(issues).each do |issue|
      why = refusals(issue, prs, owner, started) { |path| yield path }
      return [issue["number"], skipped] if why.empty?

      skipped[issue["number"]] = why.join("。")
    end
    [nil, skipped]
  end

  def waiting(issues)
    issues.select { |i| IssuePlan.found?(i) && (i["labels"].map { |l| l["name"] } & [LABEL, IssuePlan::LABEL]).empty? }.sort_by { |i| i["number"] }
  end

  def refusals(issue, prs, owner, started)
    error = IssuePlan.error(issue)
    IssuePlan.refusals(issue, prs, owner) +
      [("issueの「コード」の行が、今のファイルにない。すでに直ったか、書き換えられている" if error && error["code"] && !there?(error["code"], yield(error["path"]))),
       ("直近24時間に#{started}回始めた（#{MAX_PER_DAY}回まで）" if started >= MAX_PER_DAY)].compact
  end

  def there?(code, lines) = Array(lines).any? { |l| l.strip[0, ScreenErrors::MAX_CODE] == code }

  # Shown in the public log.
  def summary(number, skipped, post:, on:)
    lines = skipped.map { |n, why| "- ##{n} は始めない: #{why}" }
    lines << if number.nil? then "- AIが自動で始めるissueはない"
             elsif !on then "- 変数 AI_AUTO_START が true ではないので、##{number} を始めない"
             else "- ##{number} #{post ? "をAIが直し始めた" : "を始める予定（試しに動かしたので、始めていない）"}"
             end
    "#{lines.join("\n")}\n"
  end

  class Repo < ErrorIssues::Repo
    def open_errors = list("repos/#{@name}/issues?state=open&labels=#{IssuePlan::FOUND}&per_page=100").reject { |i| i["pull_request"] }
    def open_prs = JSON.parse(run("gh", "pr", "list", "--repo", @name, "--state", "open", "--limit", "200", "--json", "headRefName,isCrossRepository"))

    # Starts by hand count too, as they use the same allowance.
    def started_since(time)
      JSON.parse(run("gh", "api", "repos/#{@name}/actions/workflows/#{WORKFLOW}/runs?event=workflow_dispatch&per_page=1&created=%3E%3D#{time.utc.iso8601}")).fetch("total_count")
    end

    def lines(path)
      text, status = Open3.capture2("git", "show", "#{@sha}:#{path}", err: File::NULL)
      text.force_encoding("UTF-8").scrub.lines if status.success?
    end

    # The label first: when the start fails, a red run is better than starting again and again.
    def start(number)
      ensure_label(LABEL, "1d76db", "AIが自動で直し始めたissue")
      run("gh", "api", "-X", "POST", "repos/#{@name}/issues/#{number}/labels", "--input", "-", stdin: JSON.generate(labels: [LABEL]))
      run("gh", "workflow", "run", WORKFLOW, "--repo", @name, "--ref", "develop", "-f", "issue_number=#{number}", "-f", "post=true")
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: auto_start.rb [--post]" unless [[], ["--post"]].include?(ARGV)
  post = ARGV == ["--post"]
  on = ENV["AI_AUTO_START"] == "true"
  repo = AutoStart::Repo.new(ENV.fetch("REPO"), post: post)
  started = repo.started_since(Time.now - 24 * 60 * 60)
  number, skipped = AutoStart.pick(repo.open_errors, repo.open_prs, ENV.fetch("OWNER"), started) { |path| repo.lines(path) }
  repo.start(number) if number && post && on
  puts AutoStart.summary(number, skipped, post: post, on: on)
end
