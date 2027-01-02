# Makes a lint rule out of a merged fix (.github/workflows/recurrence.yml).
#   recurrence.rb refuse PR.json FILES.json              prints why no rule is made from the pull request, or nothing
#   recurrence.rb input PR.json ISSUE.json OUT_DIR       writes what Claude gets: issue.md, fix.diff, fixes.txt
#   recurrence.rb examples EXECUTION.json OUT_DIR        prints ok= and why=. Writes examples.json when it may be shown
#   recurrence.rb answer EXECUTION.json OUT_DIR          prints choice=rule|none|stop and why=. Writes answer.json when it may be shown
#   recurrence.rb job ANSWER.json EXAMPLES.json SHA      prints the job for frontend/app/lint/try.mjs
#   recurrence.rb judge ANSWER.json EXAMPLES.json SHA HITS.json OUT_DIR   prints verdict=pass|back|stop and why=. Writes judged.json, and failure.md for the next attempt
#   recurrence.rb summary DIR                            prints what came out, in Markdown
# Claude says that a rule works. Only the code before and after the fix, and the examples of another Claude, show it.
require "json"
require "open3"
require "fileutils"
require_relative "issue_plan"

module Recurrence
  APP = "frontend/app/".freeze
  SOURCE = %r{\Afrontend/app/src/.+\.tsx?\z}
  CHOICES = { "既存のルールを有効にする" => "rule", "ルールを自作する" => "rule", "ルールにしない" => "none" }.freeze
  EXAMPLES = 4
  NEED = 3
  PAST = 20
  HIDDEN = "答えの中身を公開できない。脆弱性の話かもしれない".freeze

  module_function

  # pr and files are those of the REST API.
  def refusals(pull, files)
    paths = files.map { |f| f["filename"] }
    [("マージされていない" unless pull["merged"]),
     ("develop へのPRではない" unless pull.dig("base", "ref") == "develop"),
     ("issueを直すAIのPRではない" unless pull.dig("user", "login") == IssuePlan::BOT && issue(pull) && pull.dig("head", "repo", "full_name") == pull.dig("base", "repo", "full_name")),
     ("画面（#{APP}src）を変えていない" if paths.none? { |p| p.start_with?("#{APP}src/") }),
     ("画面のほかも変えている。今は画面の修正だけを対象にする" unless paths.all? { |p| p.start_with?(APP) }),
     ("ログインに関係するファイルを変えている" if paths.any?(IssuePlan::SENSITIVE))].compact
  end

  def issue(pull) = pull.dig("head", "ref").to_s[%r{\Aai/issue-(\d+)\z}, 1]

  # Without the numbers of the pull requests. The fix itself is left out.
  def fixes(titles, title) = titles.reject { |t| t.start_with?(title) }.map { |t| "- #{t.delete_prefix("fix: ").sub(/ \(#\d+\)\z/, "")}" }.join("\n")

  def clear?(answer, *texts)
    IssuePlan.clear?(answer["weak_points"], IssuePlan::UNFIXED) && texts.none? { |t| t.to_s.match?(IssuePlan::SENSITIVE) }
  end

  # [examples, why not]
  def examples(answer)
    list = answer.is_a?(Hash) ? answer["examples"] : nil
    return [nil, "例がない"] unless list.is_a?(Array) && list.size == EXAMPLES
    return [nil, HIDDEN] unless list.all? { |e| clear?(answer, *e.values_at("feature", "file", "why", "difference")) }
    return [nil, "例のファイルが、画面のものではない"] unless list.all? { |e| e["file"].match?(SOURCE) && !e["file"].include?("..") }

    [list, nil]
  end

  # [choice, why]. What a rule is called becomes the name of a file.
  def answer(answer)
    choice = CHOICES[answer["choice"]] if answer.is_a?(Hash)
    return ["stop", "答えがない"] unless choice
    return ["stop", HIDDEN] unless clear?(answer, answer["mistake"], answer["reason"])
    return ["none", nil] if choice == "none"

    made, existing = answer.values_at("new_rule", "existing_rule")
    return ["stop", "ルールの中身がない"] unless answer["choice"] == "ルールを自作する" ? made : existing
    return ["stop", "ルールの名前が、英小文字とハイフンではない"] if answer["choice"] == "ルールを自作する" && !made["name"].match?(/\A[a-z][a-z0-9-]{2,60}\z/)

    ["rule", nil]
  end

  # For try.mjs, whose paths start at the app.
  def rule(answer)
    files = { "files" => [answer["files"]] }
    return files.merge("made" => answer["new_rule"]) if answer["choice"] == "ルールを自作する"

    options = JSON.parse(answer["existing_rule"]["options"])
    files.merge("existing" => { "name" => answer["existing_rule"]["name"], "options" => options.is_a?(Array) ? options : [options] })
  rescue JSON::ParserError
    files.merge("existing" => { "name" => answer["existing_rule"]["name"], "options" => [] })
  end

  def texts(sets) = sets.flat_map { |set, files| files.map { |path, code| { "set" => set, "path" => path.delete_prefix(APP), "code" => code } } }

  # { set => { path => code } }. now: the app today. past: the changes merged last, which were right.
  def sets(repo, sha, examples)
    { "before" => repo.changed(sha).transform_values(&:first).compact, "after" => repo.changed(sha).transform_values(&:last).compact, "now" => repo.source }
      .merge(repo.past(sha).flat_map { |c| [["past-before #{c}", repo.changed(c).transform_values(&:first).compact], ["past-after #{c}", repo.changed(c).transform_values(&:last).compact]] }.to_h)
      .merge(examples.each_with_index.flat_map { |e, i| [["wrong #{i}", { e["file"] => e["wrong"] }], ["right #{i}", { e["file"] => e["right"] }]] }.to_h)
  end

  def printed(text)
    JSON.parse(text.lines.last.to_s)
  rescue JSON::ParserError
    nil
  end

  # result: what try.mjs printed. lines: { path => [old lines, new lines] } that the fix changed. titles: { sha => title } of the past changes
  def judge(result, lines:, examples:, titles:)
    return done("back", ["ルールを動かせない: 結果がない"]) unless result.is_a?(Hash) && (result["error"].is_a?(String) || result["hits"].is_a?(Array))
    return done("back", [result["error"]]) if result["error"]

    hits = Hash.new { |_, _| [] }.merge(result["hits"].group_by { |h| h["set"] })
    now = hits["now"].map { |h| h.slice("path", "line") }
    return done("stop", ["ログインに関係するファイルに違反があり、公開できない"]) if now.any? { |h| h["path"].match?(IssuePlan::SENSITIVE) }

    caught = examples.each_index.reject { |i| hits["wrong #{i}"].empty? }
    problems = [*about_the_fix(hits, lines), *about_past(hits, titles, lines), *about_examples(hits, examples, caught)]
    done(problems.empty? ? "pass" : "back", problems, "now" => now, "caught" => caught)
  end

  def done(verdict, problems, rest = {}) = { "verdict" => verdict, "problems" => problems, "now" => [], "caught" => [] }.merge(rest)

  def touching(hits, lines, side) = hits.select { |h| lines.fetch(h["path"], [[], []])[side].any? { |n| n.between?(h["line"], h["end"]) } }
  def fixed(hits, lines) = touching(hits["before"], lines, 0)

  def about_the_fix(hits, lines)
    there, still = fixed(hits, lines), touching(hits["after"], lines, 1)
    [("直す前のコードで、直した場所に違反が出ない。直す前に出た違反:\n\n#{list(hits["before"])}" if there.empty?),
     ("直したあとも、直した場所に違反が出る:\n\n#{list(still)}" unless still.empty?),
     ("直しても、違反の数が減らない" if !there.empty? && still.empty? && hits["after"].size >= hits["before"].size)].compact
  end

  # The change that brought the mistake is often among them. What it added there does not speak against the rule.
  def about_past(hits, titles, lines)
    brought = fixed(hits, lines).map { |h| h.values_at("path", "text") }
    titles.filter_map do |sha, title|
      before = hits["past-before #{sha}"].map { |h| h["path"] }.tally
      added = hits["past-after #{sha}"].reject { |h| brought.include?(h.values_at("path", "text")) }.group_by { |h| h["path"] }.select { |path, list| list.size > before.fetch(path, 0) }.values.flatten
      "これまでにマージした変更「#{title}」で、新しい違反が出る:\n\n#{list(added)}" unless added.empty?
    end
  end

  def about_examples(hits, examples, caught)
    missed = examples.each_index.to_a - caught
    wrong = examples.each_index.reject { |i| hits["right #{i}"].empty? }
    [("同じ誤りを別の機能に書いた例#{examples.size}つのうち、#{caught.size}つしか止めない（#{NEED}つ以上止める）。逃した例:\n\n#{missed.map { |i| example(examples[i], "wrong") + "\nなぜ誤りか: #{examples[i]["why"]}" }.join("\n\n")}" if caught.size < NEED),
     ("正しく書いた例に違反が出る:\n\n#{wrong.map { |i| example(examples[i], "right") }.join("\n\n")}" unless wrong.empty?)].compact
  end

  def example(example, kind) = "#{example["feature"]}\n\n```tsx\n// #{example["file"]}\n#{example[kind]}\n```"
  def list(hits) = hits.empty? ? "- なし" : hits.first(10).map { |h| "- #{h["path"]}:#{h["line"]} #{h["message"].to_s[0, 200]}" }.join("\n")

  # log: of every attempt, [choice, why, answer, judged]
  def summary(refused:, examples:, log:)
    return "ルールを作らない。\n\n#{refused}" unless refused.empty?
    return "ルールを作る前に止まった。#{examples}" unless examples.empty?

    "#{log.each_with_index.map { |(choice, why, answer, judged), i| "## #{i + 1}回目\n\n#{attempt(choice, why, answer, judged)}" }.join("\n\n")}\n"
  end

  def attempt(choice, why, answer, judged)
    return "止まった。#{why}" if choice == "stop" || judged&.fetch("verdict") == "stop"

    about = "原因になった誤り: #{answer["mistake"]}\n\n#{answer["choice"]}: #{answer["reason"]}"
    return about if choice == "none"

    name = answer["new_rule"] ? "#{answer["new_rule"]["name"]}（#{answer["new_rule"]["code"].lines.size}行）" : answer["existing_rule"]["name"]
    result = judged["verdict"] == "pass" ? "条件を満たした。誤った例#{EXAMPLES}つのうち#{judged["caught"].size}つを止めた。" : "条件を満たさなかった。\n\n#{judged["problems"].map { |p| "- #{p.lines.first.strip}" }.join("\n")}"
    others = "今のコードの違反: #{judged["now"].size}か所\n\n#{judged["now"].map { |h| "- #{h["path"]}:#{h["line"]}" }.join("\n")}"
    "#{about}\n\nルール: #{name}\n\n#{result}\n\n#{others}".strip
  end

  # The history of the repository, with HEAD at the branch that the rules go to.
  class Repo
    def source = git("ls-files", "-z", "--", "#{APP}src").split("\0").grep(SOURCE).to_h { |path| [path, File.read(path, encoding: "UTF-8")] }

    # { path => [before, after] }, nil where the file is not there
    def changed(sha)
      @changed ||= {}
      @changed[sha] ||= git("diff", "--name-only", "-z", "--no-renames", "#{sha}^", sha, "--", "#{APP}src").split("\0").grep(SOURCE).to_h { |path| [path, [show("#{sha}^", path), show(sha, path)]] }
    end

    def past(sha) = titles(sha).keys

    def titles(sha)
      @titles ||= git("log", "--first-parent", "-n", (PAST + 1).to_s, "--format=%H %s", "--", "#{APP}src").lines(chomp: true).to_h { |l| l.split(" ", 2) }.except(sha).first(PAST).to_h
    end

    # { path from the app => [old lines, new lines] }. Where lines were only added, the old lines are the two around them.
    def lines(sha)
      file = nil
      git("diff", "-U0", "--no-renames", "#{sha}^", sha, "--", "#{APP}src").each_line(chomp: true).with_object({}) do |line, found|
        file = $1 if line =~ %r{\Adiff --git a/.+ b/#{APP}(.+)\z}
        next unless line =~ /\A@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/

        old, olds, new, news = $1.to_i, ($2 || 1).to_i, $3.to_i, ($4 || 1).to_i
        sides = found[file] ||= [[], []]
        sides[0].concat(olds.zero? ? [old, old + 1] : [*old...(old + olds)])
        sides[1].concat([*new...(new + news)])
      end
    end

    def diff(sha) = git("diff", "--no-renames", "#{sha}^", sha)
    def fixes(sha) = git("log", "--first-parent", "--format=%s", sha).lines(chomp: true).grep(/\Afix(\(|:)/)

    private

    def show(commit, path)
      out, _err, status = Open3.capture3("git", "show", "#{commit}:#{path}")
      out.force_encoding("UTF-8").scrub if status.success?
    end

    def git(*args)
      out, err, status = Open3.capture3("git", *args)
      status.success? ? out.force_encoding("UTF-8").scrub : abort("git #{args.first} failed: #{err}")
    end
  end
end

if $PROGRAM_NAME == __FILE__
  command, *args = ARGV
  read = ->(path) { File.file?(path) ? File.read(path, encoding: "UTF-8") : "" }
  json = ->(path) { JSON.parse(read.(path)) }
  write = ->(dir, name, text) { FileUtils.mkdir_p(dir) && File.write("#{dir}/#{name}", text) }
  repo = Recurrence::Repo.new
  case command
  when "refuse" then puts Recurrence.refusals(json.(args.fetch(0)), json.(args.fetch(1))).map { |r| "- #{r}" }
  when "input"
    pull, dir = json.(args.fetch(0)), args.fetch(2)
    sha = pull["merge_commit_sha"]
    write.(dir, "issue.md", IssuePlan.issue_text(json.(args.fetch(1))))
    write.(dir, "fix.diff", repo.diff(sha))
    write.(dir, "fixes.txt", "#{Recurrence.fixes(repo.fixes(sha), pull["title"])}\n")
  when "examples"
    list, why = Recurrence.examples(IssuePlan.structured(read.(args.fetch(0))))
    write.(args.fetch(1), "examples.json", JSON.generate(list)) if list
    puts "ok=#{!list.nil?}", "why=#{why}"
  when "answer"
    answer = IssuePlan.structured(read.(args.fetch(0)))
    choice, why = Recurrence.answer(answer)
    write.(args.fetch(1), "answer.json", JSON.generate(answer)) unless choice == "stop"
    puts "choice=#{choice}", "why=#{why}"
  when "job"
    puts JSON.generate("rule" => Recurrence.rule(json.(args.fetch(0))), "texts" => Recurrence.texts(Recurrence.sets(repo, args.fetch(2), json.(args.fetch(1)))))
  when "judge"
    done = Recurrence.judge(Recurrence.printed(read.(args.fetch(3))), lines: repo.lines(args.fetch(2)), examples: json.(args.fetch(1)), titles: repo.titles(args.fetch(2)))
    write.(args.fetch(4), "judged.json", JSON.generate(done))
    write.(args.fetch(4), "failure.md", "# 前の回の答えが落ちた理由\n\n#{done["problems"].join("\n\n")}\n") if done["verdict"] == "back"
    puts "verdict=#{done["verdict"]}", "why=#{done["problems"].first.to_s.lines.first.to_s.strip if done["verdict"] == "stop"}"
  when "summary"
    log = (1..3).filter_map do |i|
      choice = ENV["CHOICE_#{i}"].to_s
      [choice, ENV["WHY_#{i}"], *%w[answer judged].map { |f| json.("#{args.fetch(0)}/#{i}/#{f}.json") if File.file?("#{args[0]}/#{i}/#{f}.json") }] unless choice.empty?
    end
    puts Recurrence.summary(refused: ENV["REFUSED"].to_s, examples: ENV["EXAMPLES_WHY"].to_s, log: log)
  else abort "usage: recurrence.rb refuse|input|examples|answer|job|judge|summary"
  end
end
