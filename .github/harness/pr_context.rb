# Gathers what Claude cannot fetch itself (it has no network): GitHub release notes between
# the old and new versions. Also finds the CI workflows this PR triggers, for ci_results.rb.
require "json"
require "open3"
require "fileutils"

module PrContext
  UPDATE_LINE = /^(?:Bumps|Updates) (?:\[([^\]]+)\]|`([^`]+)`).* from (\S+?) to (\S+?)\.?$/
  REPO_URL = %r{https://github\.com/([\w.-]+)/([\w.-]+)}
  CHANGELOG_FILE = /\A(?:changelog|changes|history|news|release[-_]?notes)(?:\.(?:md|markdown|txt|rst|rdoc))?\z/i
  GUIDE_FILE = /\A(?!.*\.(?:json|ya?ml|js|ts|rb|png|svg)\z).*(?:upgrad|migrat)/i
  HEADING_VERSION = /^\#+\s+(?:\S*@)?(?:version\s+)?\[?v?(\d+\.\d+(?:\.\d+)*)\b/i
  PLAIN_VERSION = /^v?(\d+\.\d+\.\d+)\b/
  BREAKING = /breaking|drop(?:s|ped)? support|^.*\w\)?!:/i

  module_function

  # body: Dependabot PR body. The repo comes from the first GitHub link after each update line.
  def parse_updates(body)
    sections = body.to_s.lines.slice_before { |l| l.match?(/^(?:Bumps|Updates) /) }
    sections.filter_map do |sec|
      m = sec.first.strip.match(UPDATE_LINE) or next
      repo = sec.join[REPO_URL] && "#{$1}/#{$2.delete_suffix(".git")}"
      repo = nil if repo&.start_with?("dependabot/")
      { name: m[1] || m[2], from: m[3], to: m[4], repo: repo }
    end
  end

  # Dependabot cuts long bodies; then some updates have no line here and no release notes.
  def truncation_notice(body, updates)
    total = body.to_s[/with (\d+) updates/, 1]&.to_i
    return nil unless total && updates.size < total

    "# PRの本文が途中で切れている\n\n" \
      "本文に載っていた更新は#{total}件のうち#{updates.size}件（#{updates.map { |u| u[:name] }.join("、")}）。" \
      "残りの更新はリリースノートを集められていない。`.pr-context/diff.patch` で版を確かめ、中身は `unverified` に書く。\n"
  end

  def version(str)
    num = str.to_s[/\d+(?:\.\d+)*/] or return nil
    Gem::Version.new(num)
  end

  def majors(updates)
    updates.select do |u|
      from, to = version(u[:from]), version(u[:to])
      from && to && from.segments.first != to.segments.first
    end
  end

  def select_releases(releases, from:, to:)
    lo = version(from)
    hi = version(to)
    releases
      .reject { |r| r["prerelease"] || r["draft"] }
      .filter_map { |r| (v = version(r["tag_name"])) && [v, r] }
      .select { |v, _| v > lo && v <= hi }
      .sort_by(&:first).map(&:last)
  end

  # Returns {relative path => text}. Nothing is cut: the index says what to read first.
  # changelogs and guides: {path in the package's repository => text}
  def note_files(update, releases, changelogs, guides)
    files = {}
    rows = releases.map do |r|
      path = "releases/#{safe(r["tag_name"])}.md"
      files[path] = "# #{r["tag_name"]}\n\n#{r["body"]}\n"
      { path: path, size: r["body"].to_s.size, major: version(r["tag_name"]).segments.drop(1).all?(&:zero?), breaking: r["body"].to_s.match?(BREAKING) }
    end
    ranged = changelogs.filter_map { |path, text| (part = changelog_range(text, from: update[:from], to: update[:to])) && ["changelog/#{safe(path)}", part] }
    guide_files = guides.map { |path, text| ["guides/#{safe(path)}", text] }
    files.merge!(ranged.to_h, guide_files.to_h)
    files.merge("INDEX.md" => index(update, rows, ranged, guide_files))
  end

  def safe(name) = name.gsub(/[^\w.@-]+/, "_").gsub("..", "_")

  def index(update, rows, changelogs, guides)
    sorted = rows.sort_by.with_index { |r, i| [r[:major] ? 0 : (r[:breaking] ? 1 : 2), i] }
    releases = sorted.map do |r|
      marks = [("major" if r[:major]), ("破壊的変更の記載あり" if r[:breaking]), "#{r[:size]}字"].compact
      "- `#{r[:path]}`（#{marks.join("、")}）"
    end
    list = ->(title, items, none) { items.empty? ? "#{title}: #{none}\n" : "#{title}:\n\n#{items.join("\n")}\n" }
    sized = ->(pairs) { pairs.map { |path, text| "- `#{path}`（#{text.size}字）" } }
    ["# #{update[:name]} #{update[:from]} → #{update[:to]}（#{update[:repo]}）\n",
     list.call("GitHubのリリース", releases, "この範囲のものは見つからなかった"),
     list.call("変更履歴（この範囲の部分だけ）", sized.call(changelogs), "この範囲のものは見つからなかった"),
     list.call("移行ガイド", sized.call(guides), "見つからなかった")].join("\n")
  end

  # The part of a changelog after `from` up to `to`; nil when it has no such version.
  def changelog_range(text, from:, to:)
    heading = text.match?(HEADING_VERSION) ? HEADING_VERSION : PLAIN_VERSION
    lo = version(from)
    hi = version(to)
    parts = text.lines.slice_before { |l| l.match?(heading) }.select do |lines|
      v = lines.first[heading, 1] && version(lines.first[heading, 1])
      v && v > lo && v <= hi
    end
    parts.empty? ? nil : parts.map(&:join).join
  end

  # Returns [changelogs, migration guides].
  def pick_docs(paths)
    changelogs = paths.select { |f| File.basename(f).match?(CHANGELOG_FILE) }
    [changelogs, (paths - changelogs).select { |f| f.match?(GUIDE_FILE) }]
  end

  # workflows: {filename => parsed YAML}. YAML 1.1 may parse the "on" key as true.
  def ci_runs(workflows, changed_files, base:)
    workflows.filter_map do |file, wf|
      on = wf["on"] || wf[true]
      next unless on.is_a?(Hash) && on.key?("pull_request")

      pr = on["pull_request"] || {}
      branches = pr["branches"]
      next if branches && !branches.include?(base)

      paths = pr["paths"]
      next if paths && changed_files.none? { |f| paths.any? { |p| File.fnmatch(p, f, File::FNM_DOTMATCH) } }

      steps = (wf["jobs"] || {}).values.flat_map { |j| j["steps"] || [] }
      commands = steps.select { |s| s["run"] }.map { |s| [s["name"], s["run"].strip].compact.join(": ") }
      { name: wf["name"] || file, file: file, commands: commands }
    end
  end

  def gh(*args)
    out, _err, status = Open3.capture3("gh", "api", *args)
    status.success? ? out.force_encoding("UTF-8").scrub : nil
  end

  def fetch_releases(repo)
    (gh("--paginate", "repos/#{repo}/releases?per_page=100", "--jq", ".[]") || "").lines.flat_map do |l|
      JSON.parse(l)
    rescue JSON::ParserError
      []
    end
  end

  # The files at the new version's tag, or on the default branch when the tag is named otherwise.
  def fetch_docs(update)
    repo = "repos/#{update[:repo]}"
    tag = ["v#{update[:to]}", update[:to], "#{update[:name]}@#{update[:to]}"].find { |t| gh("#{repo}/git/ref/tags/#{t}") }
    ref = tag ? "?ref=#{tag}" : ""
    list = ->(dir) { JSON.parse(gh("#{repo}/contents/#{dir}#{ref}") || "[]").then { |x| x.is_a?(Array) ? x : [] } }
    entries = list.call("") + list.call("docs") + list.call("packages/#{update[:name].split("/").last}")
    entries += entries.select { |e| e["type"] == "dir" && e["name"].match?(GUIDE_FILE) }.flat_map { |e| list.call(e["path"]) }
    picked = pick_docs(entries.select { |e| e["type"] == "file" }.map { |e| e["path"] })
    picked.map { |paths| paths.to_h { |f| [f, gh("-H", "Accept: application/vnd.github.raw", "#{repo}/contents/#{f}#{ref}").to_s] } }
  end

  def write_notes(dir, update)
    into = File.join(dir, safe(update[:name]))
    files = if update[:repo]
              releases = select_releases(fetch_releases(update[:repo]), from: update[:from], to: update[:to])
              note_files(update, releases, *fetch_docs(update))
            else
              { "INDEX.md" => "# #{update[:name]}\n\nPRの本文にGitHubのリポジトリがなかった。\n" }
            end
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(into, path)))
      File.write(File.join(into, path), text)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  pr = JSON.parse($stdin.read)
  case ARGV[0]
  when "release-notes"
    dir = ARGV.fetch(1)
    FileUtils.mkdir_p(dir)
    updates = PrContext.parse_updates(pr["body"])
    notice = PrContext.truncation_notice(pr["body"], updates)
    File.write(File.join(dir, "_本文が途中で切れている.md"), notice) if notice
    updates.map { |u| Thread.new { PrContext.write_notes(dir, u) } }.each(&:join)
  else
    abort "usage: pr_context.rb release-notes DIR < pr.json"
  end
end
