# Judges what another Claude said about a change that passed the checks (.github/workflows/issue_attempt.yml).
#   change_review.rb judge EXECUTION.json OUT_DIR   prints verdict=pass|back|stop and why=. Writes review.json, and review.md for the next attempt
#   change_review.rb section REVIEW.json            prints the part of the pull request body
#   change_review.rb found REVIEW.json SHOWN.json   prints SHOWN.json with the problems from before that the reviewer found
# pass: no heavy finding. back: the next attempt gets the findings. stop: a person has to look.
require "json"
require "fileutils"
require_relative "issue_change"

module ChangeReview
  LENSES = { "security" => "セキュリティ", "test" => "テスト", "document" => "ドキュメント", "impact" => "影響範囲", "log" => "ログとエラーの扱い", "ai" => "AIがやりがちな誤り" }.freeze
  ANSWERS = %w[問題なし 指摘あり 分からない].freeze
  SEVERITIES = %w[Critical Major Minor Nit].freeze
  HEAVY = %w[Critical Major].freeze

  module_function

  # The block gives the code of a file after the change, or nil. Nothing of a finding that may not be shown is returned.
  def judge(answer, &code)
    why = LENSES.filter_map { |key, name| unusable(answer.is_a?(Hash) ? answer[key] : nil)&.then { |w| "#{name}: #{w}" } }
    return done("stop", why) unless why.empty?

    heavy, light = LENSES.keys.flat_map { |key| answer[key]["findings"] }.partition { |f| HEAVY.include?(f["severity"]) }
    shown = heavy.filter_map { |f| show(f, code) }
    if shown.size < heavy.size
      return done("stop", ["差し戻す指摘のうち#{heavy.size - shown.size}件は、中身を公開できないか、書かれた行が見つからない"])
    end

    open = light.filter_map { |f| show(f, code) }
    all = Array(answer["existing_problems"])
    existing = all.filter_map { |p| show(p, code)&.slice("place", "happens") if p.is_a?(Hash) }
    done(heavy.empty? ? "pass" : "back", [], "heavy" => shown, "light" => open, "hidden" => open.size < light.size,
                                             "existing" => existing, "existing_hidden" => all.size - existing.size)
  end

  def done(verdict, why, rest = {}) = { "verdict" => verdict, "why" => why, "heavy" => [], "light" => [], "hidden" => false, "existing" => [], "existing_hidden" => 0 }.merge(rest)

  # Why the answer of a lens cannot be used, or nil.
  def unusable(lens)
    return "答えがない" unless lens.is_a?(Hash) && ANSWERS.include?(lens["answer"]) && lens["findings"].is_a?(Array)
    return "「分からない」と答えた" if lens["answer"] == "分からない"
    return "「指摘あり」なのに、指摘がない" if lens["answer"] == "指摘あり" && lens["findings"].empty?

    "重要度の分からない指摘がある" unless lens["findings"].all? { |f| f.is_a?(Hash) && SEVERITIES.include?(f["severity"]) }
  end

  # The finding as everyone may see it, or nil. A made-up finding usually points at a line that is not there.
  def show(finding, code)
    texts = finding.values_at("file", "quote", "happens", "fix").map(&:to_s)
    return unless IssuePlan.clear?(finding["weak_points"], IssuePlan::UNFIXED) && texts.none?(IssuePlan::SENSITIVE)

    place = IssueChange.place_of(texts[0], texts[1], code)
    place && { "severity" => finding["severity"], "place" => place, "happens" => texts[2], "fix" => texts[3] }
  end

  # A file of the repository, not through a link that leads out of it.
  def code(root, path)
    file = File.realpath(File.join(root, path))
    File.read(file, encoding: "UTF-8").scrub if file.start_with?("#{File.realpath(root)}/") && File.file?(file)
  rescue SystemCallError, ArgumentError
    nil
  end

  def item(finding, fix: false)
    "- #{finding["severity"]} `#{finding["place"]}` #{IssueChange.line(finding["happens"])}#{"\n  - 直し方の案: #{IssueChange.line(finding["fix"])}" if fix}"
  end

  def for_the_next(done)
    "# 審査で差し戻された\n\n別のAIが変更を審査し、次の問題を挙げた。検査（型チェック、テスト、ビルドなど）には通っている。\n\n#{done["heavy"].map { |f| item(f, fix: true) }.join("\n")}\n"
  end

  def section(done)
    parts = ["## 審査\n\n別のAIが、決まった#{LENSES.size}つの観点（#{LENSES.values.join("、")}）で審査し、差し戻す指摘（CriticalとMajor）はなかった。"]
    parts << "軽い指摘:\n\n#{done["light"].map { |f| item(f) }.join("\n")}" unless done["light"].empty?
    parts << "軽い指摘の中に、ここに載せていないものがある。脆弱性の話かもしれないか、書かれた行が見つからなかった。" if done["hidden"]
    parts << "この変更とは関係なく、前からある問題のうち、#{done["existing_hidden"]}件はここに載せていない。脆弱性の話かもしれないか、書かれた行が見つからなかった。" if done["existing_hidden"].positive?
    parts.join("\n\n")
  end

  # Both are problems apart from the issue, and a person decides about them in one place.
  def found(done, shown)
    places = shown["other_problems"].map { |o| o["place"] }
    shown.merge("other_problems" => shown["other_problems"] + done["existing"].reject { |e| places.include?(e["place"]) },
                "hidden_problems" => shown["hidden_problems"] || done["existing_hidden"].positive?)
  end
end

if $PROGRAM_NAME == __FILE__
  command, *args = ARGV
  case command
  when "judge"
    text = File.file?(args.fetch(0)) ? File.read(args[0], encoding: "UTF-8") : ""
    done = ChangeReview.judge(IssuePlan.structured(text)) { |file| ChangeReview.code(".", file) }
    FileUtils.mkdir_p(args.fetch(1))
    File.write("#{args[1]}/review.json", JSON.generate(done))
    File.write("#{args[1]}/review.md", ChangeReview.for_the_next(done)) if done["verdict"] == "back"
    puts "verdict=#{done["verdict"]}", "why=#{done["why"].join("。")}"
  when "section" then puts ChangeReview.section(JSON.parse(File.read(args.fetch(0), encoding: "UTF-8")))
  when "found" then puts JSON.generate(ChangeReview.found(*args.first(2).map { |path| JSON.parse(File.read(path, encoding: "UTF-8")) }))
  else abort "usage: change_review.rb judge|section|found"
  end
end
