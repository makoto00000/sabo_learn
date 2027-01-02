# For issues labelled ai-implement (.github/workflows/issue_plan.yml):
#   issue_plan.rb check ISSUE.json PRS.json OWNER   prints why the issue is refused, or nothing
#   issue_plan.rb text ISSUE.json                   prints what Claude gets
#   issue_plan.rb error ISSUE.json                  prints the error that the issue is about, or nothing
#   issue_plan.rb render EXECUTION.json RUN_URL ERROR   prints the comment
#   issue_plan.rb go EXECUTION.json ERROR               prints the plan when it can go on, or nothing
require "json"
require "pathname"
require_relative "report_issue"

module IssuePlan
  LABEL = "ai-implement".freeze
  MAX_PRS = 2
  MAX_FILES = 10
  FEATURE = "機能の追加".freeze
  BUG = "不具合の修正".freeze
  # The issues that error_issues.rb files
  FOUND = "error-found".freeze
  BOT = "github-actions[bot]".freeze
  # What decides pass or fail, or what the tests cannot judge.
  OFF_LIMITS = %r{\A\.github/|(\A|/)(CLAUDE\.md|package(-lock)?\.json|eslint-suppressions\.json|\.eslintrc[^/]*|\.prettierrc[^/]*|tsconfig[^/]*\.json|[^/]+\.(config|setup)\.[a-z]+)\z|\Aapi/(migrations/|wrangler[^/]*\.jsonc|build\.mjs)|\Afrontend/app/(__tests__/)?lint/|\A(frontend/app/__tests__|api/test)/(?!.+\.test\.tsx?\z)}
  # Only these have checks that can say whether a change works.
  CHECKED = %r{\A(frontend/app/(?!e2e/)|api/)}
  # Plans that change these often describe what is weak today. Claude's answer alone can miss it.
  SENSITIVE = %r{auth|token|session|cookie|google|password|secret|credential|cors|\Asocket-server/|\Aapi/src/(index|login|user)\.ts}i
  # What Claude answers about its text before it may be shown to everyone.
  QUESTIONS = %w[permission others_data secrets].freeze
  # Asked about each problem that stays after the fix.
  UNFIXED = [*QUESTIONS, "abuse"].freeze

  module_function

  # prs: open pull requests with headRefName and isCrossRepository
  def refusals(issue, prs, owner)
    ours = prs.reject { |p| p["isCrossRepository"] }.map { |p| p["headRefName"] }.grep(%r{\Aai/issue-\d+\z})
    [("issueではなく、PRである" if issue.key?("pull_request")),
     ("issueが開いていない" unless issue["state"] == "open"),
     ("作者がオーナーではない。オーナーが内容を確かめ、自分のissueとして書き直す" unless issue.dig("user", "login") == owner || found?(issue)),
     ("Reactの中で止まったエラーで、修正が同じエラーを直したかをスクリプトで確かめられない。人が直す" if in_react?(issue)),
     ("エラーの種類か場所を、issueから読み取れない" if found?(issue) && !in_react?(issue) && error(issue).nil?),
     ("このissueを直すAIのPRが、すでに開いている" if ours.include?("ai/issue-#{issue["number"]}")),
     ("AIが作った、開いているPRが#{ours.size}件ある（#{MAX_PRS}件まで）" if ours.size >= MAX_PRS)].compact
  end

  # A script wrote it, and only the owner can put a label on it or edit it.
  def found?(issue) = issue.dig("user", "login") == BOT && Array(issue["labels"]).any? { |l| l["name"] == FOUND }

  # In a test React says this in words, without the number, and names no line of ours.
  def in_react?(issue) = found?(issue) && issue["body"].to_s.match?(/^内容: Minified React error/)

  # What ErrorIssues.render wrote. A screen has the line itself in place of the method.
  def error(issue)
    return if !found?(issue) || in_react?(issue)

    body = issue["body"].to_s.delete("\r")
    method, code = body[/^メソッド: (.+)$/, 1], body[/^コード: (.+)$/, 1]
    found = { "class" => body[/^種類: (.+)$/, 1], "path" => body[%r{/blob/\h{40}/(\S+)#L\d+$}, 1] }.merge(code && !method ? { "code" => code } : { "method" => method })
    found if found.values.all?
  end

  # Without the HTML comments, which a person reading the issue does not see.
  def issue_text(issue)
    body = issue["body"].to_s.delete("\r").gsub(/<!--.*?(-->|\z)/m, "").strip
    "# #{issue["title"]}\n\n#{body.empty? ? "（本文なし）" : body}\n"
  end

  def structured(execution)
    JSON.parse(execution).reverse.find { |m| m["type"] == "result" }&.fetch("structured_output", nil)
  rescue JSON::ParserError
    nil
  end

  def off_limits?(file)
    path = Pathname.new(file).cleanpath.to_s
    path.start_with?("/", "..") || path.match?(OFF_LIMITS)
  end

  def clear?(answers, questions) = answers.is_a?(Hash) && answers.values_at(*questions).all?("いいえ")

  # Only clear noes, on a plan that stays away from login, may be shown to everyone. Items of not_doing have their own answers.
  def showable?(plan)
    clear?(plan["weak_points"], QUESTIONS) && plan["files"].none? { |f| f.match?(SENSITIVE) }
  end

  # The plan without the items of not_doing that may not be shown.
  def public(plan)
    open = plan["not_doing"].select { |i| clear?(i["weak_points"], UNFIXED) && i.values_at("file", "text").none?(SENSITIVE) }
    plan.merge("not_doing" => open.map { |i| i["text"] }, "hidden_not_doing" => open.size < plan["not_doing"].size)
  end

  # The items, and a word when some are hidden. nil when there is nothing to say.
  def not_doing(plan)
    parts = []
    parts << yield(plan["not_doing"]) unless plan["not_doing"].empty?
    parts << "AIの計画に、ここに書いていないものがある。ログインに関係する場所か、脆弱性の話かもしれない。" if plan["hidden_not_doing"]
    "今回はやらないこと\n\n#{parts.join("\n\n")}" unless parts.empty?
  end

  # Why it cannot go on, apart from the questions.
  def stops(plan, error = nil)
    files = plan["files"]
    limited = files.select { |f| off_limits?(f) }
    unchecked = files.grep_v(CHECKED) - limited
    [("「#{FEATURE}」は、今は対象にしていない" if plan["kind"] == FEATURE),
     ("起きたエラーのissueなのに、「#{BUG}」の計画になっていない" if error && plan["kind"] != BUG),
     ("何がどうなれば終わりかが決まっていない" if plan["done_when"].empty?),
     ("変えるファイルが決まっていない" if files.empty?),
     ("変えるファイルが#{files.size}個ある（#{MAX_FILES}個まで）" if files.size > MAX_FILES),
     ("AIに変えさせないファイルが含まれる: #{limited.map { |f| code(f) }.join("、")}" unless limited.empty?),
     ("検査のしかたが決まっていないファイルが含まれる: #{unchecked.map { |f| code(f) }.join("、")}" unless unchecked.empty?)].compact
  end

  def go?(plan, error = nil) = !plan.nil? && showable?(plan) && stops(plan, error).empty? && plan["questions"].empty?

  def render(plan, run_url, exists, error = nil)
    return "AIの調査に失敗した。もう一度 `#{LABEL}` を付けると、やり直す。\n\n実行ログ: #{run_url}\n" if plan.nil?

    unless showable?(plan)
      return "ログインや権限、秘密の値に関わる可能性があるので、調査の結果を公開のコメントには載せない。手元のClaude Codeで進める。\n"
    end

    stops = stops(plan, error)
    questions = plan["questions"]
    head = if !stops.empty? then "この内容では、AIに直させない。\n\n#{list(stops, raw: true)}"
           elsif !questions.empty? then "決めてほしいことがあるので、ここで止まった。"
           else "計画がまとまった。"
           end
    parts = [head]
    unless questions.empty?
      asked = questions.map { |q| "#{q["question"]}（#{q["why"]}）" }
      parts << "## 決めてほしいこと\n\n#{list(asked)}"
      parts << "このissueの本文に答えを書き足して、もう一度 `#{LABEL}` を付ける。コメントに書いた答えは、AIに渡らない。" if stops.empty?
    end
    files = plan["files"].map { |f| "#{code(f)}#{"（新しいファイル）" unless exists.call(f)}" }
    parts << "## 計画\n\n#{text(plan["summary"])}\n\n種類: #{plan["kind"]}\n\nなぜ: #{text(plan["problem"])}"
    parts << "### 終わりの条件\n\n#{list(plan["done_when"])}" unless plan["done_when"].empty?
    parts << "### 変えるファイル\n\n#{list(files, raw: true)}" unless files.empty?
    not_doing(public(plan)) { |items| list(items) }&.then { |t| parts << "### #{t}" }
    "#{parts.join("\n\n")}\n\n[実行ログ](#{run_url})\n"
  end

  def text(value) = ReportIssue.plain(value)
  def code(file) = "`#{text(file.delete("`\n"))}`"
  def list(items, raw: false) = items.map { |i| "- #{raw ? i : text(i).gsub(/\s*\n\s*/, " ")}" }.join("\n")
end

if $PROGRAM_NAME == __FILE__
  command, *args = ARGV
  read = ->(path) { File.read(path, encoding: "UTF-8") }
  case command
  when "check" then puts IssuePlan.refusals(JSON.parse(read.(args[0])), JSON.parse(read.(args[1])), args.fetch(2))
  when "text" then print IssuePlan.issue_text(JSON.parse(read.(args.fetch(0))))
  when "error" then IssuePlan.error(JSON.parse(read.(args.fetch(0))))&.then { |e| puts JSON.generate(e) }
  when "go", "render"
    plan = File.file?(args[0]) ? IssuePlan.structured(read.(args[0])) : nil
    error = args[-1].to_s.start_with?("{") ? JSON.parse(args[-1]) : nil
    if command == "go"
      puts JSON.generate(IssuePlan.public(plan).merge("error" => error)) if IssuePlan.go?(plan, error)
      exit
    end
    print IssuePlan.render(plan, args.fetch(1), ->(f) { File.exist?(f) }, error)
  else abort "usage: issue_plan.rb check|text|error|render|go"
  end
end
