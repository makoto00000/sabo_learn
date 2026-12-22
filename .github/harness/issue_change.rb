# Judges what Claude changed for a labelled issue (.github/workflows/issue_attempt.yml, issue_plan.yml).
#   issue_change.rb inspect PLAN.json            problems of the staged change, or nothing (run in the checkout)
#   issue_change.rb areas                        frontend=true|false and backend=true|false for the staged change
#   issue_change.rb tests DIR                    staged test files under DIR, relative to it
#   issue_change.rb shown EXECUTION.json         Claude's answers, without text that may not be public
#   issue_change.rb title PLAN.json                            the pull request title
#   issue_change.rb body NUMBER PLAN.json SHOWN.json ATTEMPT   the pull request body
require "json"
require "open3"
require_relative "issue_plan"

module IssueChange
  MAX_LINES = 300
  TEST = %r{\Afrontend/app/__tests__/.+\.test\.tsx?\z|\Abackend/spec/.+_spec\.rb\z}
  OFF = /eslint-disable|@ts-(?:ignore|expect-error|nocheck)|rubocop:(?:disable|todo)|:nocov:/
  SKIPPED = /\b(?:it|test|describe|context)\.(?:skip|only|todo)\b|\b[xf](?:it|test|describe|context|specify)\b|^\s*(?:skip|pending)\b|\bskip:|\bpending:/
  CASES = /^\s*(?:it|test|specify)\b/
  CHECKS = /\bexpect\b|\bis_expected\b/

  TYPES = { "不具合の修正" => "fix", "動作を変えない整理" => "refactor" }.freeze

  module_function

  # changes: path, status (A/M/D/T), mode, added, deleted (nil when binary), before, after (nil when absent)
  def problems(plan, changes)
    return ["何も変えていない"] if changes.empty?

    lines = changes.sum { |c| c["added"].to_i + c["deleted"].to_i }
    list = changes.flat_map { |c| file_problems(plan, c) }
    list << "#{changes.size}ファイルを変えた（#{IssuePlan::MAX_FILES}まで）" if changes.size > IssuePlan::MAX_FILES
    list << "#{lines}行を変えた（#{MAX_LINES}行まで）" if lines > MAX_LINES
    if plan["kind"] == "不具合の修正" && changes.none? { |c| c["path"].match?(TEST) && c["after"] }
      list << "不具合の修正なのに、テストを足していない"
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

  # What may be shown to everyone. Anything but clear noes hides the text and leaves the last question to a person.
  def shown(result)
    clear = result && result["weak_points"].values.all?("いいえ")
    return { "summary" => nil, "unverified" => [], "found_other" => true } unless clear

    { "summary" => result["summary"], "unverified" => result["unverified"], "found_other" => result["found_other"] != "いいえ" }
  end

  # One line, so it cannot pass for the line that the check of the body reads; #1 does not link or close.
  def line(text) = IssuePlan.text(text).gsub(/\s*\n\s*/, " ").gsub(/#(?=\d)/, "#\u200B")
  def list(items) = items.map { |i| "- #{line(i)}" }.join("\n")

  # The title and the body become the commit message (CLAUDE.md).
  def pr_title(plan) = "#{TYPES.fetch(plan["kind"])}: #{line(plan["title"])}"

  def pr_body(number, plan, shown, attempt)
    parts = ["## なぜ\n\n#{line(plan["problem"])}\n\nissue ##{number} をAIが直した。マージするかは、人が差分を見て決める。\n\nCloses ##{number}",
             "## 変更したこと\n\n#{line(shown["summary"] || plan["summary"])}\n\n種類: #{plan["kind"]}",
             "## 終わりの条件\n\n#{list(plan["done_when"])}\n\n上の条件はAIが計画に書いたもので、満たしたかは確かめていない。"]
    parts << "## 今回はやらないこと\n\n#{list(plan["not_doing"])}" unless plan["not_doing"].empty?
    parts << "## 確かめたこと\n\n#{attempt}回目の修正で、変えた場所の検査（lint、テスト、frontendは型チェックとビルドも）が通った。E2Eは、このPRのCIで動く。"
    parts << "## AIが確かめていないこと\n\n#{list(shown["unverified"])}" unless shown["unverified"].empty?
    parts << if shown["found_other"]
               "AIは別の問題を見つけた可能性がある。公開しないよう、中身は書いていない。手元で確かめて、次の行を埋める。\n\n見つけた別の問題:"
             else
               "見つけた別の問題: なし"
             end
    "#{parts.join("\n\n")}\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)\n"
  end
end

if $PROGRAM_NAME == __FILE__
  command, *args = ARGV
  json = ->(path) { JSON.parse(File.read(path, encoding: "UTF-8")) }
  case command
  when "inspect" then puts IssueChange.problems(json.(args.fetch(0)), IssueChange.staged).map { |p| "- #{p}" }
  when "areas"
    paths = IssueChange.staged.map { |c| c["path"] }
    puts "frontend=#{paths.any? { |p| p.start_with?("frontend/") }}", "backend=#{paths.any? { |p| p.start_with?("backend/") }}"
  when "tests"
    dir = "#{args.fetch(0)}/"
    puts IssueChange.staged.select { |c| c["after"] && c["path"].match?(IssueChange::TEST) && c["path"].start_with?(dir) }.map { |c| c["path"].delete_prefix(dir) }
  when "shown"
    text = File.file?(args.fetch(0)) ? File.read(args[0], encoding: "UTF-8") : ""
    puts JSON.generate(IssueChange.shown(IssuePlan.structured(text)))
  when "title" then puts IssueChange.pr_title(json.(args.fetch(0)))
  when "body" then print IssueChange.pr_body(Integer(args.fetch(0)), json.(args.fetch(1)), json.(args.fetch(2)), Integer(args.fetch(3)))
  else abort "usage: issue_change.rb inspect|areas|tests|shown|title|body"
  end
end
