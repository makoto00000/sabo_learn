# Judges whether the packages an npm update brings in accept the Node versions this repository uses.
# Claude misread such a range once (#130), so npm's own semver decides and Claude reads the verdicts:
#   .pr-context/node.md    for Claude
#   .pr-context/node.json  for the comment script
require "json"
require "yaml"
require "open3"
require_relative "pr_context"

module NodeEngines
  LOCK = "package-lock.json".freeze
  SEMVER = 'const s=require(process.argv[1]);const p=JSON.parse(require("fs").readFileSync(0));' \
           "console.log(JSON.stringify(p.map(([v,r])=>s.satisfies(v,r))))".freeze

  module_function

  # pairs: [[version, range], ...]. Returns booleans, or nil when npm's semver cannot be run.
  def satisfies(pairs)
    root, status = Open3.capture2("npm", "root", "-g")
    return nil unless status.success?

    out, status = Open3.capture2("node", "-e", SEMVER, File.join(root.strip, "npm/node_modules/semver"), stdin_data: JSON.generate(pairs))
    status.success? ? JSON.parse(out) : nil
  rescue SystemCallError
    nil
  end

  # {version => [files that declare it]}: Dockerfiles in dir or above it, and workflow jobs that run in dir.
  def node_versions(root, dir)
    parents = dir.split("/").each_index.map { |i| dir.split("/")[0..i].join("/") }
    docker = parents.flat_map { |d| Dir[File.join(root, d, "Dockerfile*")] }.sort.flat_map do |f|
      File.read(f).scan(/^FROM .*?\bnode:(\d+(?:\.\d+){0,2})/).map { |(v)| [v, f] }
    end
    jobs = Dir[File.join(root, ".github/workflows/*.y{a,}ml")].sort.flat_map do |f|
      (YAML.safe_load(File.read(f), aliases: true)["jobs"] || {}).values
        .select { |j| j.dig("defaults", "run", "working-directory") == dir }
        .flat_map { |j| (j["steps"] || []).filter_map { |s| s.dig("with", "node-version")&.to_s } }
        .map { |v| [v, f] }
    end
    (docker + jobs).uniq.group_by(&:first).transform_values { |list| list.map { |_, f| f.delete_prefix("#{root}/") } }
  end

  # "24" stands for the newest 24.x in setup-node and in Docker, and semver only reads three numbers.
  # nil when the version is written in another way ("lts/*").
  def newest(version)
    return unless version.match?(/\A\d+(\.\d+){0,2}\z/)

    (version.split(".") + %w[9999 9999]).first(3).join(".")
  end

  # Packages limited to another platform are in the lockfile but never installed on Linux x64.
  def installed_here?(entry)
    { "os" => "linux", "cpu" => "x64", "libc" => "glibc" }.all? do |key, mine|
      list = Array(entry[key])
      list.empty? || list.include?(mine) || (list.all? { |v| v.start_with?("!") } && !list.include?("!#{mine}"))
    end
  end

  def packages(lock)
    lock.fetch("packages", {}).filter_map do |path, e|
      next unless path.include?("node_modules/") && e["version"] && installed_here?(e)

      { "path" => path, "name" => path.split("node_modules/").last, "version" => e["version"], "range" => (e["engines"]["node"] if e["engines"].is_a?(Hash)) }
    end
  end

  # updates: PrContext.parse_updates. Indirect packages count only when this PR brings them in.
  def check(dir, versions, base_lock, head_lock, updates)
    result = { "dir" => dir, "node" => versions, "updates" => [], "indirect" => [] }
    head = packages(head_lock)
    ranges = head.filter_map { |p| p["range"] }.uniq
    node = versions.keys.map { |v| newest(v) }
    pairs = node.product(ranges)
    verdicts = satisfies(pairs) unless node.empty? || node.include?(nil)
    return result.merge("unknown" => true) if verdicts.nil?

    outside = pairs.zip(verdicts).reject(&:last).map { |(_, range), _| range }
    head.each { |p| p["ok"] = !outside.include?(p["range"]) }
    direct = updates.filter_map { |u| head.find { |p| p["path"] == "node_modules/#{u[:name]}" } }
    known = packages(base_lock).map { |p| p.values_at("name", "version") }
    indirect = (head - direct).reject { |p| p["ok"] || known.include?(p.values_at("name", "version")) }
    result.merge("updates" => direct, "indirect" => indirect.uniq { |p| p.values_at("name", "version") })
  end

  def package(entry) = "`#{entry["name"]}` #{entry["version"]}#{"（`#{entry["range"]}`）" if entry["range"]}"

  def repo_versions(result) = result["node"].map { |v, files| "#{v}（#{files.map { |f| "`#{f}`" }.join("、")}）" }.join("、")

  def render(results)
    return "npmのパッケージは更新されない。\n" if results.empty?

    results.map do |r|
      next "## #{r["dir"]}\n\n判定できなかった。\n" if r["unknown"]

      lines = ["## #{r["dir"]}", "", "リポジトリのNodeの版: #{repo_versions(r)}", ""]
      lines += r["updates"].map { |u| "- #{u["range"].nil? ? "指定なし" : (u["ok"] ? "範囲の中" : "範囲の外")}: #{package(u)}" }
      lines += r["indirect"].map { |u| "- 間接の依存で範囲の外: #{package(u)}" }
      lines.join("\n") + "\n"
    end.join("\n")
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: node_engines.rb BASE REPO OUT_DIR < pr.json" unless ARGV.size == 3
  base, repo, out = ARGV
  pr = JSON.parse($stdin.read)
  updates = PrContext.parse_updates(pr["body"])
  locks = pr.fetch("files", []).map { |f| f["path"] }.select { |f| File.basename(f) == NodeEngines::LOCK && File.exist?(f) }
  results = locks.map do |f|
    old, status = Open3.capture2("gh", "api", "-H", "Accept: application/vnd.github.raw", "repos/#{repo}/contents/#{f}?ref=#{base}")
    NodeEngines.check(File.dirname(f), NodeEngines.node_versions(".", File.dirname(f)),
                      status.success? ? JSON.parse(old) : {}, JSON.parse(File.read(f)), updates)
  end
  File.write(File.join(out, "node.md"), NodeEngines.render(results))
  File.write(File.join(out, "node.json"), JSON.generate(results))
  print NodeEngines.render(results)
end
