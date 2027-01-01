# Checks that a pull request says which other problems were found on the way, or that there were none.
# It cannot tell whether "なし" is true; it only makes sure the question was answered.
require "open3"

module FoundIssuesCheck
  LINE = /^[ \t]*(?:[-*][ \t]+)?見つけた別の問題[ \t]*[:：](.*)$/.freeze
  NUMBERS = /\A#\d+(?:[ \t]*[,、][ \t]*#\d+)*\z/.freeze
  HOW = "「見つけた別の問題: なし」か「見つけた別の問題: #番号」と書く（CLAUDE.md）".freeze

  module_function

  # Yields each issue number; the block answers whether that issue exists.
  def error(body)
    text = body.to_s.gsub("\r", "").gsub(/<!--.*?(-->|\z)/m, "").gsub(/^(`{3,}|~{3,}).*?^\1/m, "")
    values = text.scan(LINE).map { |v| v.first.strip }
    return "本文に「見つけた別の問題:」の行がない。#{HOW}" if values.empty?

    bad = values.reject { |v| v == "なし" || v.match?(NUMBERS) }
    return "「見つけた別の問題:」の答えが空か、決まった形ではない。#{HOW}" unless bad.empty?

    missing = values.flat_map { |v| v.scan(/\d+/) }.map(&:to_i).uniq.reject { |n| yield n }
    "issueが見つからない: #{missing.map { |n| "##{n}" }.join(", ")}" unless missing.empty?
  end

  # The body as it is now. The event holds the one from when the run was made, and a run that waits for an
  # approval starts long after that.
  def body(repo, number)
    out, err, status = Open3.capture3("gh", "api", "repos/#{repo}/pulls/#{number}", "--jq", ".body // \"\"")
    abort "::error::##{number} の本文を読めなかった: #{err.strip}" unless status.success?
    out.force_encoding("UTF-8")
  end

  # A pull request has an issue number too, but it is not an issue.
  def issue?(repo, number)
    out, err, status = Open3.capture3("gh", "api", "repos/#{repo}/issues/#{number}", "--jq", "has(\"pull_request\")")
    return out.strip == "false" if status.success?
    return false if err.match?(/HTTP (404|410)/)

    abort "::error::##{number} を確かめられなかった: #{err.strip}"
  end
end

if $PROGRAM_NAME == __FILE__
  repo = ENV.fetch("REPO")
  error = FoundIssuesCheck.error(FoundIssuesCheck.body(repo, ENV.fetch("NUMBER"))) { |n| FoundIssuesCheck.issue?(repo, n) }
  abort "::error::#{error}" if error
  puts "OK"
end
