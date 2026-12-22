# Says whether a Dependabot PR meets the conditions for merging without a person.
# The comment shows the verdict; the merge job asks again right before it merges.
# Claude's answers can only stop a merge, and anything unknown stops it too.
#   .pr-context/published.json  {package => when the new version was published, or null}
require "json"
require "time"
require "net/http"
require_relative "ci_results"
require_relative "e2e_catalog"
require_relative "pr_context"

module Automerge
  MIN_AGE_DAYS = 7
  DEPENDENCY_FILES = %w[package.json package-lock.json Gemfile Gemfile.lock].freeze

  module_function

  # pr: {"body", "files"} from `gh pr view --json body,files`
  def judge(pr, **facts)
    updates = PrContext.parse_updates(pr["body"])
    reasons(updates: updates, truncated: !PrContext.truncation_notice(pr["body"], updates).nil?,
            files: pr.fetch("files", []).map { |f| f["path"] }, **facts)
  end

  # ci, node, published: contents of ci-results.json, node.json and published.json, or nil when missing.
  # decisions, screens: how many items the comment leaves to a person, or nil when unknown.
  # covered: how many screen checks Claude matched to an E2E test.
  # Returns the reasons not to merge; empty when every condition is met.
  def reasons(updates:, truncated:, files:, ci:, node:, published:, decisions:, screens:, covered: 0, now: Time.now)
    majors = PrContext.majors(updates).map { |u| "#{u[:name]} #{u[:from]} → #{u[:to]}" }
    [
      ("更新するパッケージが分からない" if updates.empty?),
      ("PRの本文が途中で切れていて、更新の一部が分からない" if truncated),
      ("majorの更新を含む（#{majors.join("、")}）" unless majors.empty?),
      files_reason(files), ci_reason(ci), node_reason(node), *age_reasons(updates, published || {}, now),
      ("AIの調査結果が分からない" if decisions.nil? || screens.nil?),
      ("人が決めることが#{decisions}件ある" if decisions&.positive?),
      ("画面で確かめることが#{screens}件ある" if screens&.positive?),
      ("E2Eに任せた確認が#{covered}件あるが、E2Eが成功していない" if covered&.positive? && !e2e_passed?(ci))
    ].compact
  end

  # Workflow files hold the Claude token and the right to merge, so a person reads changes to them.
  def files_reason(files)
    return "変えるファイルが分からない" if files.empty?

    others = files.reject { |f| DEPENDENCY_FILES.include?(File.basename(f)) }
    "依存の宣言とlockfile以外のファイルを変える（#{others.join("、")}）" unless others.empty?
  end

  def ci_reason(ci)
    return "CIの結果が分からない" if ci.nil?
    return "このPRで走るCIがない" if ci.empty?

    bad = ci.reject { |r| r["conclusion"] == "success" }
    "CIが通っていない（#{bad.map { |r| "#{r["name"]}: #{CiResults.label(r["conclusion"])}" }.join("、")}）" unless bad.empty?
  end

  def e2e_passed?(ci) = (ci || []).any? { |r| r["name"] == E2eCatalog::CI_NAME && r["conclusion"] == "success" }

  def node_reason(node)
    return "Nodeの版が対応範囲に入るか分からない" if node.nil? || node.any? { |r| r["unknown"] }

    names = node.flat_map { |r| r["updates"].reject { |u| u["ok"] } + r["indirect"] }.map { |u| u["name"] }
    "Nodeの版が対応範囲の外（#{names.first(3).join("、")}#{"、ほか#{names.size - 3}件" if names.size > 3}）" unless names.empty?
  end

  # New versions wait a week, because a malicious release is often found and pulled within days.
  def age_reasons(updates, published, now)
    known, unknown = updates.map { |u| u[:name] }.partition { |n| published[n] }
    young = known.select { |n| now - Time.parse(published[n]) < MIN_AGE_DAYS * 86_400 }
    [("公開から#{MIN_AGE_DAYS}日たっていない（#{young.join("、")}）" unless young.empty?),
     ("公開日が分からない（#{unknown.join("、")}）" unless unknown.empty?)]
  end

  def ecosystem(files)
    names = files.map { |f| File.basename(f) }
    return :npm if names.include?("package-lock.json")

    names.include?("Gemfile.lock") ? :rubygems : :github
  end

  def published_at(ecosystem, update, get: method(:http_get))
    name = update[:name].gsub("/", "%2F")
    case ecosystem
    when :npm
      JSON.parse(get.call("https://registry.npmjs.org/#{name}") || "{}").dig("time", update[:to])
    when :rubygems
      JSON.parse(get.call("https://rubygems.org/api/v1/versions/#{name}.json") || "[]").find { |v| v["number"] == update[:to] }&.fetch("created_at")
    else
      # A tag such as v7 moves between releases, so only a full version has a date.
      return nil unless update[:to].match?(/\Av?\d+\.\d+\.\d+\z/) && update[:repo]

      PrContext.fetch_releases(update[:repo]).find { |r| r["tag_name"].delete_prefix("v") == update[:to].delete_prefix("v") }&.fetch("published_at")
    end
  rescue JSON::ParserError
    nil
  end

  def http_get(url)
    res = Net::HTTP.get_response(URI(url))
    res.is_a?(Net::HTTPSuccess) ? res.body : nil
  rescue SystemCallError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError
    nil
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: automerge.rb OUT_DIR < pr.json" unless ARGV.size == 1
  pr = JSON.parse($stdin.read)
  kind = Automerge.ecosystem(pr.fetch("files", []).map { |f| f["path"] })
  dates = PrContext.parse_updates(pr["body"]).map { |u| Thread.new { [u[:name], Automerge.published_at(kind, u)] } }.to_h(&:value)
  File.write(File.join(ARGV[0], "published.json"), JSON.generate(dates))
  dates.each { |name, at| puts "#{name}: #{at || "unknown"}" }
end
