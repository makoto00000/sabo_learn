# Gathers what Claude cannot fetch itself (it has no network and cannot see CI):
# GitHub release notes between the old and new versions, and the CI workflows this PR triggers.
require "json"
require "yaml"
require "open3"
require "fileutils"

module PrContext
  UPDATE_LINE = /^(?:Bumps|Updates) (?:\[([^\]]+)\]|`([^`]+)`).* from (\S+?) to (\S+?)\.?$/
  REPO_URL = %r{https://github\.com/([\w.-]+)/([\w.-]+)}
  NOTE_LIMIT = 40_000
  BODY_LIMIT = 4_000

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

  def select_releases(releases, from:, to:)
    lo = version(from)
    hi = version(to)
    releases
      .reject { |r| r["prerelease"] || r["draft"] }
      .filter_map { |r| (v = version(r["tag_name"])) && [v, r] }
      .select { |v, _| v > lo && v <= hi }
      .sort_by(&:first).map(&:last)
  end

  # Major releases (x.0.0) go first so breaking changes survive the size limit.
  def render_notes(update, releases, limit: NOTE_LIMIT)
    head = "# #{update[:name]} #{update[:from]} → #{update[:to]}（#{update[:repo]}）\n\n"
    return head + "GitHubのリリースで、この範囲のものは見つからなかった。\n" if releases.empty?

    major = releases.select { |r| version(r["tag_name"]).segments.drop(1).all?(&:zero?) }
    picked = []
    size = 0
    (major + (releases - major)).each do |r|
      text = "## #{r["tag_name"]}\n\n#{r["body"].to_s[0, BODY_LIMIT]}\n\n"
      break if size + text.size > limit && !picked.empty?

      picked << r
      size += text.size
    end
    note = picked.size < releases.size ? "#{releases.size}件のうち#{picked.size}件を載せた（majorの版を先に選んだ）。\n\n" : ""
    head + note + releases.select { |r| picked.include?(r) }
                          .map { |r| "## #{r["tag_name"]}\n\n#{r["body"].to_s[0, BODY_LIMIT]}\n" }.join("\n")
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

  def render_ci(runs)
    return "このPRで走るCIはない。\n" if runs.empty?

    runs.map do |r|
      "## #{r[:name]}（.github/workflows/#{r[:file]}）\n\n" + r[:commands].map { |c| "- `#{c.gsub("\n", "; ")}`" }.join("\n") + "\n"
    end.join("\n")
  end

  def fetch_releases(repo)
    out, status = Open3.capture2("gh", "api", "--paginate", "repos/#{repo}/releases?per_page=100", "--jq", ".[]")
    return [] unless status.success?

    out.lines.flat_map do |l|
      JSON.parse(l)
    rescue JSON::ParserError
      []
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
    updates.each do |u|
      releases = u[:repo] ? PrContext.select_releases(PrContext.fetch_releases(u[:repo]), from: u[:from], to: u[:to]) : []
      text = u[:repo] ? PrContext.render_notes(u, releases) : "# #{u[:name]}\n\nPRの本文にGitHubのリポジトリがなかった。\n"
      File.write(File.join(dir, "#{u[:name].gsub(/[^\w.-]/, "_")}.md"), text)
    end
  when "ci"
    workflows = Dir[File.join(ARGV.fetch(1), "*.y{a,}ml")].to_h do |f|
      [File.basename(f), YAML.safe_load(File.read(f), aliases: true)]
    end
    files = pr.fetch("files", []).map { |f| f["path"] }
    print PrContext.render_ci(PrContext.ci_runs(workflows, files, base: ARGV.fetch(2, "develop")))
  else
    abort "usage: pr_context.rb release-notes DIR < pr.json | ci WORKFLOWS_DIR [BASE] < pr.json"
  end
end
