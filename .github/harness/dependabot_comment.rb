# Builds the single PR comment for stage 1 (Dependabot PR investigation)
# and finds the existing one so the workflow updates it instead of adding more.
require "json"
require "digest"
require_relative "automerge"
require_relative "ci_results"
require_relative "e2e_catalog"
require_relative "node_engines"
require_relative "pr_context"

module DependabotComment
  MARKER = "<!-- sabo-harness:dependabot-pr-comment -->".freeze
  BOT_LOGIN = "github-actions[bot]".freeze
  FOOTER = "調査はAI、CIとNodeとマージの判定はスクリプトがした。".freeze
  # Matched only at the top of the comment, where Claude's text cannot reach.
  LEFT_TO_PEOPLE = /\A#{Regexp.escape(MARKER)}\n<!-- sabo-harness:key=(\h+) -->\n<!-- sabo-harness:left-to-people=(\d+),(\d+),(\d+) -->$/
  VERSION_LINE = /^(?:Bumps|Updates) .* from \S+ to \S+/

  module_function

  # data: Hash shaped by dependabot_pr_comment.schema.json, or nil when Claude failed.
  # key: from update_key; only a successful comment carries it, so a failed run is retried.
  # ci, node: results from ci_results.rb and node_engines.rb; majors and updates: from PrContext.
  # automerge: reasons from automerge.rb; merges: whether this run goes on to merge.
  # e2e: titles from e2e_catalog.rb. The script, not Claude, states these facts.
  def render(data, run_url:, key: nil, ci: nil, node: nil, majors: [], updates: [], automerge: nil, merges: false, e2e: [])
    return failure(run_url) if data.nil?

    covered, screens = split_checks(data, e2e)
    left = [decisions(data, updates), screens, covered].map(&:size).join(",")
    <<~MD
      #{MARKER}
      #{"<!-- sabo-harness:key=#{key} -->\n<!-- sabo-harness:left-to-people=#{left} -->" if key}
      ## 概要
      #{data.fetch("summary")}

      ## 危険度
      #{risk(data.fetch("risk"), majors)}

      #{automerge_section(automerge, merges)}#{ci_section(ci, data.fetch("ci_failures", []))}#{node_section(node)}## 破壊的変更
      #{bullets(data.fetch("breaking_changes"))}

      ## 使っている箇所
      #{bullets(data.fetch("usages").map { |u| "`#{u.fetch("path")}`: #{u.fetch("note")}" })}

      ## 人が決めること
      #{bullets(decisions(data, updates).map { |d| [d.fetch("question"), *d.fetch("options").map { |o| "  - #{o}" }].join("\n") })}

      ## 画面で確かめること
      #{bullets(screens.map { |c| person_line(c) })}

      #{covered_section(covered)}## AIが確かめられなかったこと
      #{bullets(data.fetch("unverified"))}

      ---
      #{FOOTER} [実行ログ](#{run_url})
    MD
  end

  # comments: parsed JSON array from GET /repos/{o}/{r}/issues/{n}/comments
  def find_comment_id(comments)
    hit = comments.find do |c|
      c.dig("user", "login") == BOT_LOGIN && c.fetch("body", "").start_with?(MARKER)
    end
    hit && hit["id"]
  end

  # pr: {"title", "body"} from `gh pr view --json title,body`.
  # Only the title and the "from X to Y" lines count; release notes may change without the versions changing.
  # salt: changes when the prompt or schema changes, so a new harness investigates again.
  def update_key(pr, salt: "")
    lines = pr.fetch("body", "").to_s.lines.map(&:strip).grep(VERSION_LINE).sort
    Digest::SHA256.hexdigest([salt, pr.fetch("title", ""), *lines].join("\n"))[0, 16]
  end

  def existing_key(comments) = record(comments)&.first

  # Returns [decisions, screen checks for people, screen checks covered by E2E] counted in the comment for the same updates, or nil.
  def left_to_people(comments, key)
    found, *counts = record(comments)
    counts.map(&:to_i) if found && found == key
  end

  def record(comments)
    id = find_comment_id(comments)
    id && comments.find { |c| c["id"] == id }.fetch("body", "").match(LEFT_TO_PEOPLE)&.captures
  end

  ABOUT_REMOVAL = /使っていない|未使用|不要|削除|外す/

  # Claude says whether each updated package is used; the script asks about the unused ones,
  # and drops Claude's own version of the same question.
  def decisions(data, updates)
    names = updates.map { |u| u[:name] }
    unused = data.fetch("dependencies", []).select { |d| d["used"] == false && names.include?(d["name"]) }
    asked = unused.map do |d|
      { "question" => "使っていない `#{d["name"]}` を削除するか（根拠: #{d["evidence"]}）", "options" => %w[削除する 残して更新する] }
    end
    asked + data.fetch("decisions").reject do |d|
      d["question"].match?(ABOUT_REMOVAL) && unused.any? { |u| d["question"].include?(u["name"]) }
    end
  end

  def risk(from_claude, majors)
    return from_claude if majors.empty?

    "high（majorの更新: #{majors.map { |u| "#{u[:name]} #{u[:from]} → #{u[:to]}" }.join("、")}）"
  end

  def automerge_section(reasons, merges)
    return "" if reasons.nil?

    verdict = if reasons.any? then "満たさない。人がマージを判断する"
              elsif merges then "満たす。マージの直前にもう一度判定し、変わらなければ自動でマージする"
              else "満たす。手動の試し実行なので、マージはしない"
              end
    "## 自動マージの条件\n#{[verdict, *reasons.map { |r| "- #{r}" }].join("\n")}\n\n"
  end

  # Returns [checks an existing E2E test covers fully, checks left to people].
  def split_checks(data, e2e)
    data.fetch("screen_checks").map { |c| e2e.include?(c["e2e"]) ? c : c.except("e2e") }
      .partition { |c| c["e2e"] && c["gap"] == E2eCatalog::NONE }
  end

  def check_line(check) = "#{check.fetch("where")}: #{check.fetch("action")} → #{check.fetch("expected")}"

  def person_line(check)
    return check_line(check) unless check["e2e"] && check["gap"]

    "#{check.fetch("where")}: #{check["gap"].delete_suffix("。")}（ほかはE2E「#{check["e2e"]}」が確かめる）"
  end

  # Claude chose the test, so the comment names it for people to check the match.
  def covered_section(checks)
    return "" if checks.empty?

    "## E2Eに任せた確認\n#{bullets(checks.map { |c| "#{check_line(c)}（E2E「#{c["e2e"]}」）" })}\n\n"
  end

  INDIRECT_LIMIT = 5

  def node_section(results)
    return "" if results.nil? || results.empty?

    "## Nodeの版\n#{results.map { |r| node_lines(r) }.join("\n")}\n\n"
  end

  def node_lines(result)
    return "`#{result["dir"]}`: 判定できなかった" if result["unknown"]

    outside = result["updates"].reject { |u| u["ok"] }
    indirect = result["indirect"]
    lines = ["`#{result["dir"]}`: リポジトリの版は#{NodeEngines.repo_versions(result)}"]
    lines += outside.map { |u| "- 範囲の外: #{NodeEngines.package(u)}" }
    unless indirect.empty?
      more = indirect.size - INDIRECT_LIMIT
      lines << "- この更新で入る間接の依存のうち、範囲の外: #{indirect.first(INDIRECT_LIMIT).map { |u| NodeEngines.package(u) }.join("、")}#{"、ほか#{more}件" if more.positive?}"
    end
    lines << "- 更新するパッケージと、この更新で入る間接の依存は、すべて範囲の中" if outside.empty? && indirect.empty?
    lines.join("\n")
  end

  def ci_section(ci, causes)
    return "" if ci.nil?
    return "## CIの結果\nこのPRで走るCIはない\n\n" if ci.empty?

    lines = ci.map do |r|
      line = "- #{CiResults.label(r["conclusion"])}: #{r["url"] ? "[#{r["name"]}](#{r["url"]})" : r["name"]}"
      next line unless r["conclusion"] == "failure"

      [line, *ci_steps(r), *causes.select { |c| c["ci"] == r["name"] }.map { |c| "  - 原因（AIの読み取り）: #{c["cause"]}" }].join("\n")
    end
    "## CIの結果\n#{lines.join("\n")}\n\n"
  end

  def ci_steps(result)
    { "failed" => "落ちたステップ", "skipped" => "実行されなかったステップ" }.filter_map do |key, label|
      names = result.fetch("failed_jobs", []).flat_map { |j| j[key] }
      "  - #{label}: #{names.join("、")}" unless names.empty?
    end
  end

  def bullets(items)
    items.empty? ? "なし" : items.map { |i| "- #{i}" }.join("\n")
  end

  def failure(run_url)
    <<~MD
      #{MARKER}
      AIの調査に失敗した。実行ログ: #{run_url}

      ---
      #{FOOTER}
    MD
  end
end

def read_context(dir, names)
  names.map do |f|
    path = File.join(dir.to_s, f)
    JSON.parse(File.read(path)) if dir && File.exist?(path)
  end
end

if $PROGRAM_NAME == __FILE__
  case ARGV[0]
  when "render"
    input = $stdin.read.to_s.strip
    data = begin
      input.empty? ? nil : JSON.parse(input)
    rescue JSON::ParserError
      nil
    end
    ci, node, published, pr = read_context(ARGV[3], %w[ci-results.json node.json published.json pr.json])
    updates = pr ? PrContext.parse_updates(pr["body"]) : []
    e2e = E2eCatalog.titles
    if data && pr
      covered, screens = DependabotComment.split_checks(data, e2e).map(&:size)
      automerge = Automerge.judge(pr, ci: ci, node: node, published: published,
                                      decisions: DependabotComment.decisions(data, updates).size, screens: screens, covered: covered)
    end
    print DependabotComment.render(data, run_url: ARGV.fetch(1), key: ARGV[2].to_s.empty? ? nil : ARGV[2], ci: ci, node: node,
                                         majors: PrContext.majors(updates), updates: updates, automerge: automerge, merges: ENV["MERGES"] == "true", e2e: e2e)
  when "verdict"
    # Prints one reason per line; no output means that the PR qualifies.
    ci, node, published, pr = read_context(ARGV.fetch(2), %w[ci-results.json node.json published.json pr.json])
    abort "pr.json is missing" if pr.nil?
    decisions, screens, covered = DependabotComment.left_to_people(JSON.parse(File.read(ARGV.fetch(3))), ARGV.fetch(1))
    puts Automerge.judge(pr, ci: ci, node: node, published: published, decisions: decisions, screens: screens, covered: covered || 0)
  when "key"
    puts DependabotComment.update_key(JSON.parse($stdin.read), salt: ARGV[1].to_s)
  when "existing-key"
    key = DependabotComment.existing_key(JSON.parse($stdin.read))
    puts key if key
  when "find"
    id = DependabotComment.find_comment_id(JSON.parse($stdin.read))
    puts id if id
  else
    abort "usage: dependabot_comment.rb render RUN_URL [KEY [PR_CONTEXT_DIR]] < structured.json | " \
          "verdict KEY PR_CONTEXT_DIR COMMENTS_JSON | find|existing-key < comments.json | key [SALT] < pr.json"
  end
end
