# Builds the single PR comment for stage 1 (Dependabot PR investigation)
# and finds the existing one so the workflow updates it instead of adding more.
require "json"
require "digest"
require_relative "ci_results"

module DependabotComment
  MARKER = "<!-- sabo-harness:dependabot-pr-comment -->".freeze
  BOT_LOGIN = "github-actions[bot]".freeze
  FOOTER = "このコメントはAIが書いた。マージの判断は人がする。".freeze
  KEY_LINE = /^<!-- sabo-harness:key=(\h+) -->$/
  VERSION_LINE = /^(?:Bumps|Updates) .* from \S+ to \S+/

  module_function

  # data: Hash shaped by dependabot_pr_comment.schema.json, or nil when Claude failed.
  # key: from update_key; only a successful comment carries it, so a failed run is retried.
  # ci: results from ci_results.rb; the script, not Claude, states how CI ended.
  def render(data, run_url:, key: nil, ci: nil)
    return failure(run_url) if data.nil?

    human, human_ci = split_by_ci(data.fetch("manual_checks"))
    unverified, unverified_ci = split_by_ci(data.fetch("unverified", []))

    <<~MD
      #{MARKER}
      #{"<!-- sabo-harness:key=#{key} -->" if key}
      ## 概要
      #{data.fetch("summary")}

      ## 危険度
      #{data.fetch("risk")}

      #{ci_section(ci, data.fetch("ci_failures", []))}## 破壊的変更
      #{bullets(data.fetch("breaking_changes"))}

      ## 使っている箇所
      #{bullets(data.fetch("usages").map { |u| "`#{u.fetch("path")}`: #{u.fetch("note")}" })}

      ## 人が確かめること
      #{bullets(human)}

      ## AIが確かめられなかったこと
      #{bullets(unverified)}
      #{folded_ci(human_ci + unverified_ci)}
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

  def existing_key(comments)
    id = find_comment_id(comments)
    body = id && comments.find { |c| c["id"] == id }.fetch("body", "")
    body && body[KEY_LINE, 1]
  end

  # Items are {"text", "ci_can_tell"}; plain strings come from the older schema.
  # Returns [texts for people, texts that CI results answer].
  def split_by_ci(items)
    ci, rest = items.partition { |i| i.is_a?(Hash) && i["ci_can_tell"] == true }
    [rest, ci].map { |list| list.map { |i| i.is_a?(Hash) ? i.fetch("text") : i } }
  end

  def ci_section(ci, causes)
    return "" if ci.nil?
    return "## CIの結果\nこのPRで走るCIはない\n\n" if ci.empty?

    lines = ci.map do |r|
      line = "- #{CiResults.label(r["conclusion"])}: #{r["url"] ? "[#{r["name"]}](#{r["url"]})" : r["name"]}"
      next line unless r["conclusion"] == "failure"

      [line, *causes.select { |c| c["ci"] == r["name"] }.map { |c| "  - 原因（AIの読み取り）: #{c["cause"]}" }].join("\n")
    end
    "## CIの結果\n#{lines.join("\n")}\n\n"
  end

  def folded_ci(texts)
    return "" if texts.empty?

    "\n<details><summary>CIの結果で分かること（AIがそう判断した項目）</summary>\n\n#{bullets(texts)}\n\n</details>\n"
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

if $PROGRAM_NAME == __FILE__
  case ARGV[0]
  when "render"
    input = $stdin.read.to_s.strip
    data = begin
      input.empty? ? nil : JSON.parse(input)
    rescue JSON::ParserError
      nil
    end
    ci = JSON.parse(File.read(ARGV[3])) if ARGV[3] && File.exist?(ARGV[3])
    print DependabotComment.render(data, run_url: ARGV.fetch(1), key: ARGV[2].to_s.empty? ? nil : ARGV[2], ci: ci)
  when "key"
    puts DependabotComment.update_key(JSON.parse($stdin.read), salt: ARGV[1].to_s)
  when "existing-key"
    key = DependabotComment.existing_key(JSON.parse($stdin.read))
    puts key if key
  when "find"
    id = DependabotComment.find_comment_id(JSON.parse($stdin.read))
    puts id if id
  else
    abort "usage: dependabot_comment.rb render RUN_URL [KEY [CI_RESULTS_JSON]] < structured.json | find|existing-key < comments.json | key [SALT] < pr.json"
  end
end
