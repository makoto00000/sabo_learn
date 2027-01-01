# Turns the errors saved by error-receiver into issues (.github/workflows/error_issues.yml):
#   error_issues.rb ERRORS.json            says what it would file
#   error_issues.rb ERRORS.json --post     files the issues
# No AI takes part. Issues and logs are public, so an error is only counted, never described, when it may be
# about login or permissions, or when a value is not in the expected form.
require "json"
require "digest"
require "open3"
require "time"
require "tmpdir"
require_relative "issue_plan"
require_relative "screen_errors"

module ErrorIssues
  LABEL = IssuePlan::FOUND
  AUTHOR = IssuePlan::BOT
  MAX_PER_RUN = 3
  MAX_OPEN = 10
  # Where the code of each app is.
  ROOTS = { "api" => "api/", ScreenErrors::APP => ScreenErrors::ROOT }.freeze
  NAMES = { "api" => "api", ScreenErrors::APP => "画面" }.freeze
  # The Worker checks the exact forms. These only make sure that a value stays on one line, whatever the language of the app.
  LINE = /\A[[:print:]]{1,200}\z/
  COUNT = ->(v) { v.is_a?(Integer) && v.positive? }
  TIME = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/
  FORMS = {
    "app" => LINE, "error_class" => LINE, "file" => %r{\A(?!.*\.\.)\w[\w./-]{0,199}\z}, "method" => LINE, "line" => COUNT,
    "route" => LINE, "detail" => LINE, "commit_sha" => /\A\h{40}\z/, "count" => COUNT, "first_seen" => TIME, "last_seen" => TIME
  }.freeze
  OPTIONAL = %w[route detail commit_sha].freeze

  module_function

  # The number of saved errors, the listed ones, and those of the screens, or nil when the text is something else.
  def read(text)
    answer = JSON.parse(text)
    return unless answer.is_a?(Hash) && answer["total"].is_a?(Integer) && answer["errors"].is_a?(Array)

    screens = answer["screens"]
    return unless screens.is_a?(Hash) && [true, false].include?(screens["full"]) && screens["errors"].is_a?(Array)

    [answer["total"], answer["errors"], screens]
  rescue JSON::ParserError
    nil
  end

  # screens: what ScreenErrors.locate found
  def file(errors, repo, screens = { located: [], lost: [], no_map: 0, invalid: 0, full: false })
    result = { created: [], back: [], known: 0, sensitive: 0, invalid: 0, skipped: 0 }.merge(screens.slice(:lost, :no_map, :full))
    valid, invalid = errors.partition { |e| valid?(e, repo) }
    sensitive, showable = (valid + screens[:located]).partition { |e| sensitive?(e) }
    result.update(invalid: invalid.size + screens[:invalid], sensitive: sensitive.size)

    ours = repo.issues.select { |i| i.dig("user", "login") == AUTHOR }
    # An open issue wins over closed ones with the same key.
    known = ours.sort_by { |i| i["state"] == "open" ? 1 : 0 }.to_h { |i| [found_key(i["body"]), i] }
    open = ours.count { |i| i["state"] == "open" && i["labels"].any? { |l| l["name"] == LABEL } }

    showable.sort_by { |e| -e["count"] }.each do |e|
      if (issue = known[key(e)])
        back?(issue, e) ? result[:back] << issue["number"] : result[:known] += 1
      elsif result[:created].size >= MAX_PER_RUN || open >= MAX_OPEN
        result[:skipped] += 1
      else
        title, body = render(e, repo)
        result[:created] << { number: repo.create_issue(title, body), title: title }
        open += 1
      end
    end
    result
  end

  def valid?(error, repo)
    return false unless error.is_a?(Hash) && error.keys.sort == FORMS.keys.sort

    FORMS.all? { |name, form| error[name].nil? ? OPTIONAL.include?(name) : fits?(form, error[name]) } &&
      error["app"] != ScreenErrors::APP && ROOTS.key?(error["app"]) && repo.exist?(path(error))
  end

  def fits?(form, value) = form.is_a?(Proc) ? form.call(value) : value.is_a?(String) && form.match?(value)

  def path(error) = ROOTS.fetch(error["app"]) + error["file"]

  def sensitive?(error)
    [(path(error) if error["file"]), *error.values_at("error_class", "method", "route", "detail", "screen", "code")].compact.any? { |v| v.match?(IssuePlan::SENSITIVE) }
  end

  def back?(issue, error) = issue["state"] == "closed" && Time.parse(error["last_seen"]) > Time.parse(issue["closed_at"])

  def key(error) = Digest::SHA256.hexdigest(error.values_at("app", "error_class", "file", error.key?("code") ? "code" : "method").join("\n"))[0, 16]
  def marker(error) = "<!-- sabo-harness:error=#{key(error)} -->"
  def found_key(body) = body.to_s[/<!-- sabo-harness:error=(\h{16}) -->/, 1]

  def render(error, repo)
    commit = error["commit_sha"] if error["commit_sha"] && repo.in_history?(error["commit_sha"])
    facts = { "種類" => "error_class", "メソッド" => "method", "経路" => "route", "画面" => "screen", "内容" => "detail", "コード" => "code" }
            .filter_map { |name, field| "#{name}: #{error[field]}" if error[field] }.join("\n")
    react = error["detail"].to_s[/\AMinified React error #(\d+)\z/, 1] if error["code"]
    fence = "`" * [3, (facts.scan(/`+/).map(&:size).max || 0) + 1].max
    body = <<~BODY
      #{marker(error)}
      動いているアプリで起きたエラーです。スクリプトが記録から作りました。原因はまだ調べていません。

      ### 起きたこと

      #{fence}
      #{facts}
      #{fence}

      ### 場所

      #{repo.permalink(path(error), error["line"], commit)}

      #{"Reactの中で止まったエラーなので、場所は行ではなく、起きた部品を指しています。エラーの意味は https://react.dev/errors/#{react} にあります。\n\n" if react}#{commit ? "エラーが起きたときのコードへのリンクです。" : "動いていたコードの版が分からないので、行がずれていることがあります。"}

      ### 回数

      #{error["count"]}回（最初は #{error["first_seen"]}、最後は #{error["last_seen"]}。issueを作った時点）
    BODY
    [ReportIssue.plain("#{NAMES[error["app"]]}で#{error["error_class"]}が起きている（#{[error["file"], error["method"]].compact.join(" の ")}）"), body]
  end

  # Shown in the public log.
  # listed of the total saved errors of the API were in the answer.
  def summary(result, total, listed, post:)
    lines = result[:created].map { |c| "- #{post ? "##{c[:number]} を作った" : "作る予定"}: #{c[:title]}" }
    lines << "- 新しく作るissueはない" if lines.empty?
    lines << "- 閉じたあとにまた起きている: #{result[:back].map { |n| "##{n}" }.join("、")}" unless result[:back].empty?
    { known: "すでにissueがある", skipped: "上限（1回に#{MAX_PER_RUN}件、開いているもの#{MAX_OPEN}件）のため見送った",
      sensitive: "ログインや権限に関わるおそれがあるので、issueにしない", invalid: "形か場所が正しくないので、issueにしない" }
      .each { |name, text| lines << "- #{text}: #{result[name]}件" if result[name].positive? }
    shown, hidden = result[:lost].partition { |e| !sensitive?(e) }
    shown.each { |e| lines << "- 画面のどこで起きたか、場所が分からない: #{e.values_at("error_class", "detail", "screen").compact.join("、")}（#{e["count"]}回）" }
    lines << "- 場所が分からず、ログインや権限に関わるおそれもある画面のエラー: #{hidden.size}件" unless hidden.empty?
    lines << "- source mapがないので、場所を調べられない画面のエラー: #{result[:no_map]}件" if result[:no_map].positive?
    lines << "- 画面のエラーが上限まで保存されていて、新しいものを保存できていない" if result[:full]
    lines << "- 保存されている#{total}件のうち、新しい#{listed}件だけを見た" if total > listed
    "#{"試しに動かしたので、issueは作っていない。\n\n" unless post}#{lines.join("\n")}\n"
  end

  # GitHub through the gh command, and the checked-out develop through git.
  class Repo
    def initialize(name, post:)
      @name = name
      @post = post
      @sha = run("git", "rev-parse", "HEAD").strip
    end

    def issues
      @issues ||= list("repos/#{@name}/issues?state=all&per_page=100").reject { |i| i["pull_request"] }
    end

    def listed_numbers = list("repos/#{@name}/issues?state=all&per_page=100").map { |i| i["number"] }

    def exist?(file) = system("git", "cat-file", "-e", "#{@sha}:#{file}", err: File::NULL)
    def in_history?(commit) = system("git", "merge-base", "--is-ancestor", commit, @sha, err: File::NULL)
    def permalink(file, line, commit) = "https://github.com/#{@name}/blob/#{commit || @sha}/#{file}#L#{line}"

    def line(commit, file, number)
      text, status = Open3.capture2("git", "show", "#{commit}:#{file}", err: File::NULL)
      text.force_encoding("UTF-8").scrub.lines[number - 1] if status.success?
    end

    # Only from our own deploys: anyone can open a pull request whose run keeps an artifact with the same name.
    def lead_back(commit, places)
      name = "screen-maps-#{commit}"
      kept = JSON.parse(run("gh", "api", "repos/#{@name}/actions/artifacts?name=#{name}&per_page=100")).fetch("artifacts").find do |a|
        from = a["workflow_run"]
        !a["expired"] && from["head_branch"] == "develop" && from["head_repository_id"] == from["repository_id"]
      end
      return unless kept

      Dir.mktmpdir do |dir|
        run("gh", "run", "download", kept["workflow_run"]["id"].to_s, "--repo", @name, "--name", name, "--dir", dir)
        ScreenErrors.lead_back(dir, places)
      end
    end

    def create_issue(title, body)
      return unless @post

      ensure_label(LABEL, "b60205", "動いているアプリで起きたエラー")
      fields = { title: title, body: body, labels: [LABEL] }
      JSON.parse(run("gh", "api", "-X", "POST", "repos/#{@name}/issues", "--input", "-", stdin: JSON.generate(fields))).fetch("number")
    end

    private

    def ensure_label(name, color, description)
      return if @label ||= list("repos/#{@name}/labels?per_page=100").any? { |l| l["name"] == name }

      fields = { name: name, color: color, description: description }
      run("gh", "api", "-X", "POST", "repos/#{@name}/labels", "--input", "-", stdin: JSON.generate(fields))
      @label = true
    end

    def list(path) = run("gh", "api", "--paginate", path, "--jq", ".[]").lines.map { |l| JSON.parse(l) }

    def run(*command, stdin: "")
      out, err, status = Open3.capture3(*command, stdin_data: stdin)
      abort "::error::#{command.first(4).join(" ")} が失敗した: #{err.strip}" unless status.success?
      out.force_encoding("UTF-8")
    end
  end
end

if $PROGRAM_NAME == __FILE__
  path, option = ARGV
  abort "usage: error_issues.rb ERRORS.json [--post]" unless path && [nil, "--post"].include?(option)
  # The answer itself is not printed: the log is public.
  total, errors, screens = ErrorIssues.read(File.read(path, encoding: "UTF-8").scrub) || abort("::error::Workerの答えが、決まった形ではない")
  post = option == "--post"
  repo = ErrorIssues::Repo.new(ENV.fetch("REPO"), post: post)
  located = ScreenErrors.locate(screens["errors"], repo).merge(full: screens["full"])
  result = ErrorIssues.file(errors, repo, located)
  puts ErrorIssues.summary(result, total, errors.size, post: post)
  # auto_start.rb looks for the new issues in the list.
  ReportIssue.wait_listed(result[:created].map { |c| c[:number] }.compact, list: -> { repo.listed_numbers }, sleeper: ->(s) { sleep s })
end
