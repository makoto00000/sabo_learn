# Files problems that were found while working on something else. How to use it: CLAUDE.md.
#   ruby .github/harness/report_issue.rb list             open issues, to choose same_as from
#   ruby .github/harness/report_issue.rb < findings.json  checks the findings (a JSON array) and files them
# The AI only answers the questions. This script checks the answers and picks the place:
# a public issue, or a private security advisory draft when a vulnerability cannot be ruled out.
# Runs on the owner's machine, whose Ruby is 2.6: do not use newer syntax here.
require "json"
require "digest"
require "erb"
require "open3"

module ReportIssue
  BASE = "develop".freeze
  LABEL = "ai-found".freeze
  NONE = "なし".freeze
  NO = "いいえ".freeze
  ANSWERS = ["はい", NO, "分からない"].freeze
  CONFIRMED = %w[動かして確かめた コードを読んだだけ].freeze
  TEXTS = %w[title file quote happens not_confirmed].freeze
  SECURITY = %w[without_permission others_data secrets].freeze
  FIELDS = (TEXTS + %w[line confirmed_by same_as security]).freeze
  MAX_PER_BRANCH = 3
  MAX_OPEN = 10

  module_function

  def errors(finding, repo)
    return ["オブジェクトではない"] unless finding.is_a?(Hash)

    list = TEXTS.reject { |k| finding[k].is_a?(String) && !finding[k].strip.empty? }.map { |k| "#{k} が空" }
    unknown = finding.keys - FIELDS
    list << "知らない欄がある: #{unknown.join(", ")}" unless unknown.empty?
    list << "confirmed_by は #{CONFIRMED.join(" / ")} のどちらか" unless CONFIRMED.include?(finding["confirmed_by"])
    list << "security の #{SECURITY.join(", ")} に #{ANSWERS.join(" / ")} で答える" unless security_answered?(finding["security"])
    open = repo.issues.select { |i| i["state"] == "open" }.map { |i| i["number"] }
    unless finding["same_as"] == NONE || open.include?(finding["same_as"])
      list << "same_as は、開いているissueの番号（数値）か「#{NONE}」"
    end
    list << quote_error(finding, repo) if list.empty?
    list.compact
  end

  def security_answered?(answers)
    answers.is_a?(Hash) && answers.keys.sort == SECURITY.sort && answers.values.all? { |v| ANSWERS.include?(v) }
  end

  # A made-up problem usually points at a line that is not there.
  def quote_error(finding, repo)
    lines = repo.lines(finding["file"])
    return "#{BASE} に #{finding["file"]} がない" if lines.nil?

    wanted = finding["quote"].strip
    found = lines.each_index.select { |i| lines[i].strip == wanted }.map { |i| i + 1 }
    return if found.include?(finding["line"])

    where = found.empty? ? "同じ行はこのファイルにない" : "同じ行は#{found.join("、")}行目にある"
    "#{BASE} の #{finding["file"]} の#{finding["line"].inspect}行目が、quote と違う（行の全体を書く）。#{where}"
  end

  def private?(finding)
    SECURITY.any? { |k| finding["security"][k] != NO }
  end

  def file(findings, repo)
    result = { numbers: [], advisories: [], skipped: [] }
    issues = repo.issues.select { |i| i["labels"].any? { |l| l["name"] == LABEL } }
    known = issues.select { |i| i["state"] == "open" }.map { |i| [found_key(i["body"]), i["number"]] }.to_h
    open = issues.count { |i| i["state"] == "open" }
    mine = issues.count { |i| i["body"].to_s.include?(branch_mark(repo.branch)) }

    # Vulnerabilities first: they have no limit.
    secret, open_ones = findings.partition { |f| private?(f) }
    secret.each { |f| result[:advisories] << (known_advisory(f, repo) || repo.create_advisory(*render(f, repo))) }
    open_ones.each do |f|
      number = f["same_as"] == NONE ? known[key(f)] : f["same_as"]
      if number.nil? && (mine >= MAX_PER_BRANCH || open >= MAX_OPEN)
        why = open >= MAX_OPEN ? "#{LABEL} の開いているissueが#{MAX_OPEN}件ある" : "このブランチから#{MAX_PER_BRANCH}件登録した"
        result[:skipped] << { title: f["title"], why: why }
        next
      end
      if number.nil?
        number = known[key(f)] = repo.create_issue(*render(f, repo))
        mine += 1
        open += 1
      end
      result[:numbers] |= [number]
    end
    result
  end

  # GitHub's list shows a new issue only after some seconds, and the next run finds duplicates by that list.
  def wait_listed(numbers, list:, sleeper:, tries: 20)
    return true if numbers.empty?

    tries.times do |i|
      sleeper.call(3) if i.positive?
      return true if (numbers - list.call).empty?
    end
    false
  end

  def known_advisory(finding, repo)
    same = repo.advisories.find { |a| %w[draft triage].include?(a["state"]) && found_key(a["description"]) == key(finding) }
    same && same["html_url"]
  end

  def key(finding)
    Digest::SHA256.hexdigest("#{finding["file"]}\n#{finding["quote"].strip}")[0, 16]
  end

  def branch_mark(branch)
    "branch=#{Digest::SHA256.hexdigest(branch)[0, 16]}"
  end

  def marker(finding, branch)
    "<!-- sabo-harness:found=#{key(finding)} #{branch_mark(branch)} -->"
  end

  def found_key(body)
    body.to_s[/<!-- sabo-harness:found=(\h{16}) /, 1]
  end

  # Keeps the text from notifying people (@name) and from hiding or forging a marker.
  def plain(text)
    text.strip.gsub(/@(?=[\w-])/, "@\u200B").gsub("<!--", "&lt;!--")
  end

  def render(finding, repo)
    quote = finding["quote"].strip
    fence = "`" * [3, (quote.scan(/`+/).map(&:size).max || 0) + 1].max
    body = <<~BODY
      #{marker(finding, repo.branch)}
      AIが、別の作業をしているときに見つけた問題です。直すかどうかは決まっていません。

      確かめ方: #{finding["confirmed_by"]}

      ### 何が起きるか

      #{plain(finding["happens"])}

      ### 場所

      #{repo.permalink(finding["file"], finding["line"])}

      #{fence}
      #{quote}
      #{fence}

      ### まだ確かめていないこと

      #{plain(finding["not_confirmed"])}
    BODY
    [plain(finding["title"]).gsub(/\s+/, " "), body]
  end

  def pr_line(numbers)
    "見つけた別の問題: #{numbers.empty? ? NONE : numbers.uniq.sort.map { |n| "##{n}" }.join(", ")}"
  end

  def summary(result)
    parts = ["PRの本文に書く行:\n  #{pr_line(result[:numbers])}"]
    unless result[:advisories].empty?
      parts << "非公開の下書きに登録した。PRには書かない。オーナーに会話で伝える:\n#{result[:advisories].map { |u| "  #{u}" }.join("\n")}"
    end
    unless result[:skipped].empty?
      parts << "上限のため登録しなかった。オーナーに会話で伝える:\n#{result[:skipped].map { |s| "  #{s[:title]}（#{s[:why]}）" }.join("\n")}"
    end
    parts.join("\n\n")
  end

  def repo_name(remote)
    remote.strip[%r{github\.com[/:]([^/]+/[^/]+?)(?:\.git)?\z}, 1]
  end

  # GitHub through the gh command, and the code of origin/develop through git.
  class Repo
    def initialize
      @name = ReportIssue.repo_name(run("git", "remote", "get-url", "origin")) || abort("originがGitHubではない")
      # Anyone can open an issue on a public repository, so a wrong gh account would go unnoticed.
      unless api("repos/#{@name}").dig("permissions", "admin")
        abort "ghのアカウントが #{@name} の管理者ではない。GH_TOKEN で管理者のトークンを渡す"
      end
      run("git", "-c", "credential.helper=", "fetch", "--quiet", "origin", BASE)
      @sha = run("git", "rev-parse", "FETCH_HEAD").strip
    end

    def issues
      @issues ||= pages("repos/#{@name}/issues?state=all&per_page=100").reject { |i| i["pull_request"] }
    end

    def listed_numbers
      pages("repos/#{@name}/issues?state=all&per_page=100").map { |i| i["number"] }
    end

    def created
      @created ||= []
    end

    def advisories
      @advisories ||= pages("repos/#{@name}/security-advisories?per_page=100")
    end

    def lines(file)
      out, _err, status = Open3.capture3("git", "show", "#{@sha}:#{file}")
      status.success? ? out.force_encoding("UTF-8").scrub.lines : nil
    end

    def branch
      @branch ||= run("git", "rev-parse", "--abbrev-ref", "HEAD").strip
    end

    def permalink(file, line)
      "https://github.com/#{@name}/blob/#{@sha}/#{file.split("/").map { |p| ERB::Util.url_encode(p) }.join("/")}#L#{line}"
    end

    def create_issue(title, body)
      ensure_label
      api("repos/#{@name}/issues", "title" => title, "body" => body, "labels" => [LABEL]).fetch("number").tap { |n| created << n }
    end

    def create_advisory(title, body)
      package = { "package" => { "ecosystem" => "other", "name" => @name } }
      made = api("repos/#{@name}/security-advisories", "summary" => title, "description" => body, "vulnerabilities" => [package])
      abort "下書きになっていない。すぐに確かめる: #{made["html_url"]}" unless made["state"] == "draft"
      made.fetch("html_url")
    end

    private

    def ensure_label
      return if @label ||= pages("repos/#{@name}/labels?per_page=100").any? { |l| l["name"] == LABEL }

      api("repos/#{@name}/labels", "name" => LABEL, "color" => "5319e7", "description" => "AIが別の作業中に見つけた問題")
      @label = true
    end

    def pages(path)
      run("gh", "api", "--paginate", path, "--jq", ".[]").lines.map { |l| JSON.parse(l) }
    end

    def api(path, fields = nil)
      return JSON.parse(run("gh", "api", path)) unless fields

      JSON.parse(run("gh", "api", "-X", "POST", path, "--input", "-", stdin: JSON.generate(fields)))
    end

    def run(*command, stdin: "")
      out, err, status = Open3.capture3(*command, stdin_data: stdin)
      abort "#{command.first(4).join(" ")} が失敗した: #{err.strip}" unless status.success?
      out.force_encoding("UTF-8")
    end
  end
end

if $PROGRAM_NAME == __FILE__
  repo = ReportIssue::Repo.new
  if ARGV == ["list"]
    repo.issues.select { |i| i["state"] == "open" }.each { |i| puts "##{i["number"]} #{i["title"]}" }
    exit
  end
  abort "usage: report_issue.rb [list] < findings.json" unless ARGV.empty?

  findings = JSON.parse($stdin.read.force_encoding("UTF-8"))
  abort "findingsは、1件以上のJSONの配列にする" unless findings.is_a?(Array) && !findings.empty?
  bad = findings.each_with_index.flat_map { |f, i| ReportIssue.errors(f, repo).map { |e| "#{i + 1}件目: #{e}" } }
  abort "1件も登録していない。直してもう一度実行する。\n#{bad.join("\n")}" unless bad.empty?

  puts ReportIssue.summary(ReportIssue.file(findings, repo))
  unless ReportIssue.wait_listed(repo.created, list: -> { repo.listed_numbers }, sleeper: ->(s) { sleep s })
    warn "登録したissueが一覧にまだ出ない。すぐにもう一度実行すると、重複するおそれがある"
  end
end
