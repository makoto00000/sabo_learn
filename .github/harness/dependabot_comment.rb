# Builds the single PR comment for stage 1 (Dependabot PR investigation)
# and finds the existing one so the workflow updates it instead of adding more.
require "json"

module DependabotComment
  MARKER = "<!-- sabo-harness:dependabot-pr-comment -->".freeze
  BOT_LOGIN = "github-actions[bot]".freeze
  FOOTER = "このコメントはAIが書いた。マージの判断は人がする。".freeze

  module_function

  # data: Hash shaped by dependabot_pr_comment.schema.json, or nil when Claude failed.
  def render(data, run_url:)
    return failure(run_url) if data.nil?

    <<~MD
      #{MARKER}
      ## 概要
      #{data.fetch("summary")}

      ## 危険度
      #{data.fetch("risk")}

      ## 破壊的変更
      #{bullets(data.fetch("breaking_changes"))}

      ## 使っている箇所
      #{bullets(data.fetch("usages").map { |u| "`#{u.fetch("path")}`: #{u.fetch("note")}" })}

      ## 人が確かめること
      #{bullets(data.fetch("manual_checks"))}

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
    print DependabotComment.render(data, run_url: ARGV.fetch(1))
  when "find"
    id = DependabotComment.find_comment_id(JSON.parse($stdin.read))
    puts id if id
  else
    abort "usage: dependabot_comment.rb render RUN_URL < structured.json | find < comments.json"
  end
end
