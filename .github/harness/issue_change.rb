# Judges what Claude changed for a labelled issue (.github/workflows/issue_attempt.yml, issue_plan.yml).
#   issue_change.rb inspect PLAN.json            problems of the staged change, or nothing (run in the checkout)
#   issue_change.rb areas                        frontend=true|false and api=true|false for the staged change
#   issue_change.rb tests DIR                    staged test files under DIR, relative to it
#   issue_change.rb reproduced ERROR LOG         fails when the log of a test run does not have the error of the issue
#   issue_change.rb shown EXECUTION.json         Claude's answers, without text that may not be public
#   issue_change.rb title PLAN.json                            the pull request title
#   issue_change.rb body NUMBER PLAN.json SHOWN.json ATTEMPT REVIEW.md   the pull request body; REVIEW.md is the part about the review
require "json"
require "open3"
require_relative "issue_plan"
require_relative "screen_errors"

module IssueChange
  MAX_LINES = 300
  TEST = %r{\Afrontend/app/__tests__/.+\.test\.tsx?\z|\Aapi/test/.+\.test\.ts\z}
  OFF = /eslint-disable|@ts-(?:ignore|expect-error|nocheck)/
  SKIPPED = /\b(?:it|test|describe|context|ctx)(?:\.\w+)*\.(?:skip|skipIf|runIf|only|todo|fails|failing)\b|\b[xf](?:it|test|describe)\b|\b(?:skip|only|todo|fails):/
  CASES = /^\s*(?:it|test)\b/
  CHECKS = /\bexpect\b/

  TYPES = { "不具合の修正" => "fix", "動作を変えない整理" => "refactor" }.freeze

  module_function

  # changes: path, status (A/M/D/T), mode, added, deleted (nil when binary), before, after (nil when absent)
  def problems(plan, changes)
    return ["何も変えていない"] if changes.empty?

    lines = changes.sum { |c| c["added"].to_i + c["deleted"].to_i }
    list = changes.flat_map { |c| file_problems(plan, c) }
    list << "#{changes.size}ファイルを変えた（#{IssuePlan::MAX_FILES}まで）" if changes.size > IssuePlan::MAX_FILES
    list << "#{lines}行を変えた（#{MAX_LINES}行まで）" if lines > MAX_LINES
    tests = changes.select { |c| c["path"].match?(TEST) && c["after"] }.map { |c| c["path"] }
    list << "不具合の修正なのに、テストを足していない" if plan["kind"] == IssuePlan::BUG && tests.empty?
    if plan["error"] && tests.none? { |t| t.start_with?(app_of(plan["error"])) }
      list << "起きたエラーの修正なのに、`#{app_of(plan["error"])}` にテストを足していない"
    end
    list
  end

  def file_problems(plan, change)
    path, before, after = change.values_at("path", "before", "after")
    new_test = change["status"] == "A" && path.match?(TEST)
    found = []
    found << "計画にないファイルを変えた" unless plan["files"].include?(path) || new_test
    found << "変えてはいけないファイルを変えた" if IssuePlan.off_limits?(path)
    found << "ふつうのファイルではない" unless after.nil? || change["mode"] == "100644"
    found << "バイナリを変えた" if change["added"].nil?
    found << "検査を止める書き方を足した" if more?(OFF, before, after)
    if path.match?(TEST)
      found << "テストを飛ばす書き方を足した" if more?(SKIPPED, before, after)
      found << "既存のテストか、その確認を減らした" if more?(CASES, after, before) || more?(CHECKS, after, before)
    end
    found.map { |f| "`#{path}`: #{f}" }
  end

  # api/ or frontend/app/
  def app_of(error) = error["path"][%r{\A.+?/(?=src/)}]

  FRAME = %r{\A\s+(?:at (?:async )?(?:new )?(?:(?<name>.*) \()?|❯ (?:(?<name>\S.*) )?)(?<path>\S+?):(?<line>\d+):\d+\)?\s*\z}

  # The same class, file and method, taken from the first place in our code, as api/src/report.ts does. For a screen,
  # the line itself in place of the method, read from the code that the tests ran (root), as screen_errors.rb does.
  # In the log an error is its class and message, and then its places.
  def reproduced?(error, log, root = ".")
    lines = log.gsub(/\e\[[\d;]*m/, "").lines(chomp: true)
    lines.each_index.select { |i| lines[i].match?(/\A#{Regexp.escape(error["class"])}(?::|\z)/) }.any? do |i|
      frames = lines.drop(i + 1).first(200).drop_while { |l| !l.match?(FRAME) }.map { |l| l.match(FRAME) }.take_while(&:itself)
      place = frames.lazy.filter_map { |f| place(f, app_of(error)) }.first
      next false unless place && place[0] == error["path"]

      error["code"] ? code_at(root, error["path"], place[2]) == error["code"] : same_name?(place[1], error["method"])
    end
  end

  def code_at(root, path, line)
    file = File.join(root, path)
    File.read(file, encoding: "UTF-8").scrub.lines[line - 1].to_s.strip[0, ScreenErrors::MAX_CODE] if File.file?(file) && line.positive?
  end

  def place(frame, app)
    file = frame["path"][%r{(?:\A|/#{Regexp.escape(app)})(src/.+)\z}, 1] unless frame["path"].include?("/node_modules/")
    file && [app + file, frame["name"].to_s[/\A(?:[\w$]+\.)*([A-Za-z_$][\w$]*)(?: \[as .*\])?\z/, 1] || "<anonymous>", frame["line"].to_i]
  end

  # The bundler adds a number to a name that is used twice.
  def same_name?(*names) = names.map { |n| n.sub(/\d+\z/, "") }.uniq.one?

  def more?(pattern, before, after) = after.to_s.scan(pattern).size > before.to_s.scan(pattern).size

  def staged(dir = ".")
    git = lambda do |*args|
      out, err, status = Open3.capture3("git", "-C", dir, *args, binmode: true)
      status.success? ? out : abort("git #{args.first} failed: #{err}")
    end
    sizes = git.("diff", "--cached", "--numstat", "-z", "--no-renames").split("\0").to_h do |row|
      added, deleted, path = row.split("\t", 3)
      [path, [added, deleted].map { |n| n == "-" ? nil : n.to_i }]
    end
    blob = ->(sha) { sha.match?(/\A0+\z/) ? nil : git.("cat-file", "blob", sha).force_encoding("UTF-8").scrub }
    git.("diff", "--cached", "--raw", "-z", "--no-renames", "--abbrev=40").split("\0").each_slice(2).map do |meta, path|
      _old_mode, mode, old, new, status = meta.delete_prefix(":").split
      added, deleted = sizes.fetch(path)
      { "path" => path.dup.force_encoding("UTF-8"), "status" => status, "mode" => mode, "added" => added, "deleted" => deleted,
        "before" => blob.(old), "after" => blob.(new) }
    end
  end

  def committed(file)
    out, _err, status = Open3.capture3("git", "show", "HEAD:#{file}")
    out.force_encoding("UTF-8").scrub if status.success?
  end

  # What may be shown to everyone. Anything but clear noes hides the text and leaves the last question to a person.
  # The block gives the code of a file before the change, or nil.
  def shown(result, &before)
    unless result && IssuePlan.clear?(result["weak_points"], IssuePlan::QUESTIONS)
      return { "summary" => nil, "unverified" => [], "other_problems" => [], "hidden_problems" => true }
    end

    all = result["other_problems"]
    open = all.select { |o| IssuePlan.clear?(o["weak_points"], IssuePlan::UNFIXED) && !o["file"].match?(IssuePlan::SENSITIVE) }.filter_map { |o| other_problem(o, before) }
    { "summary" => result["summary"], "unverified" => result["unverified"], "other_problems" => open, "hidden_problems" => open.size < all.size }
  end

  # A made-up problem usually points at a line that is not there.
  def other_problem(other, before)
    place_of(other["file"], other["quote"], before)&.then { |place| { "place" => place, "happens" => other["happens"] } }
  end

  # Where the line is: the file, and the number when the line is there once. nil when it is not there.
  def place_of(file, quote, code)
    lines = code.call(file).to_s.lines
    found = quote.strip.empty? ? [] : lines.each_index.select { |i| lines[i].strip == quote.strip }
    found.one? ? "#{file}:#{found.first + 1}" : (file unless found.empty?)
  end

  # One line, so it cannot pass for the line that the check of the body reads; #1 does not link or close.
  def line(text) = IssuePlan.text(text).gsub(/\s*\n\s*/, " ").gsub(/#(?=\d)/, "#\u200B")
  def list(items) = items.map { |i| "- #{line(i)}" }.join("\n")

  # The title and the body become the commit message (CLAUDE.md).
  def pr_title(plan) = "#{TYPES.fetch(plan["kind"])}: #{line(plan["title"])}"

  def pr_body(number, plan, shown, attempt, review = nil)
    parts = ["## なぜ\n\n#{line(plan["problem"])}\n\nissue ##{number} をAIが直した。マージするかは、人が差分を見て決める。\n\nCloses ##{number}",
             "## 変更したこと\n\n#{line(shown["summary"] || plan["summary"])}\n\n種類: #{plan["kind"]}",
             "## 終わりの条件\n\n#{list(plan["done_when"])}\n\n上の条件はAIが計画に書いたもので、満たしたかは確かめていない。"]
    IssuePlan.not_doing(plan) { |items| list(items) }&.then { |t| parts << "## #{t}" }
    parts << "## 確かめたこと\n\n#{attempt}回目の修正で、変えた場所の検査（型チェック、テスト、ビルド。frontendはlintも）が通った。E2Eは、このPRのCIで動く。"
    parts << "足したテストが、直す前のコードで、issueと同じエラー（種類、ファイル、#{plan["error"]["code"] ? "その行のコード" : "メソッド"}が同じ）を起こすことも確かめた。" if plan["error"]
    parts << review if review
    parts << "## AIが確かめていないこと\n\n#{list(shown["unverified"])}" unless shown["unverified"].empty?
    parts << other_problems(shown)
    "#{parts.join("\n\n")}\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)\n"
  end

  # Leaves the line empty when there is something to decide, so the check of the body fails until a person fills it in.
  def other_problems(shown)
    open, hidden = shown.values_at("other_problems", "hidden_problems")
    return "見つけた別の問題: なし" if open.empty? && !hidden

    parts = []
    parts << "AIが見つけた、このissueとは別の問題（人はまだ確かめていない）:\n\n#{open.map { |o| "- `#{o["place"]}` #{line(o["happens"])}" }.join("\n")}" unless open.empty?
    parts << "AIの答えに、ここに書いていないものがある。ログインに関係する場所か、脆弱性の話かもしれないか、書かれた場所が見つからなかった。手元で確かめる。" if hidden
    parts << "直すものはissueに登録し、次の行に番号を書く。なければ「なし」と書く。\n\n見つけた別の問題:"
    parts.join("\n\n")
  end
end

if $PROGRAM_NAME == __FILE__
  command, *args = ARGV
  json = ->(path) { JSON.parse(File.read(path, encoding: "UTF-8")) }
  case command
  when "inspect" then puts IssueChange.problems(json.(args.fetch(0)), IssueChange.staged).map { |p| "- #{p}" }
  when "areas"
    paths = IssueChange.staged.map { |c| c["path"] }
    puts "frontend=#{paths.any? { |p| p.start_with?("frontend/") }}", "api=#{paths.any? { |p| p.start_with?("api/") }}"
  when "tests"
    dir = "#{args.fetch(0)}/"
    puts IssueChange.staged.select { |c| c["after"] && c["path"].match?(IssueChange::TEST) && c["path"].start_with?(dir) }.map { |c| c["path"].delete_prefix(dir) }
  when "reproduced" then exit IssueChange.reproduced?(JSON.parse(args.fetch(0)), File.read(args.fetch(1), encoding: "UTF-8").scrub)
  when "shown"
    text = File.file?(args.fetch(0)) ? File.read(args[0], encoding: "UTF-8") : ""
    puts JSON.generate(IssueChange.shown(IssuePlan.structured(text)) { |file| IssueChange.committed(file) })
  when "title" then puts IssueChange.pr_title(json.(args.fetch(0)))
  when "body"
    print IssueChange.pr_body(Integer(args.fetch(0)), json.(args.fetch(1)), json.(args.fetch(2)), Integer(args.fetch(3)), File.read(args.fetch(4), encoding: "UTF-8").strip)
  else abort "usage: issue_change.rb inspect|areas|tests|reproduced|shown|title|body"
  end
end
