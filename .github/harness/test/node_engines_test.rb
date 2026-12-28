# 2026-12-21: on #130 Claude wrote that Node 21.5.0 is outside ">=20.19.0 <22.0.0 || ...". It is inside.
# A script now judges version ranges with npm's own semver, and Claude only reads the result.
require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../node_engines"

class NodeEnginesTest < Minitest::Test
  def test_satisfies_agrees_with_npm
    sentry = ">=20.19.0 <22.0.0 || >=22.12.0 <23.0.0 || >=23.2.0"
    assert_equal [true, false, false, true],
                 NodeEngines.satisfies([["21.5.0", sentry], ["21.5.0", ">=22"], ["21.5.0", "^20.19.0 || >=22.12.0"], ["22.12.0", sentry]])
  end

  def test_satisfies_is_nil_when_node_is_not_available
    old = ENV.fetch("PATH")
    ENV["PATH"] = "/nonexistent"
    assert_nil NodeEngines.satisfies([["21.5.0", ">=22"]])
  ensure
    ENV["PATH"] = old
  end

  def test_node_versions_come_from_dockerfiles_and_the_workflow_of_that_directory
    Dir.mktmpdir do |root|
      { "frontend/Dockerfile" => "FROM node:21.5.0-slim\n", "socket/Dockerfile" => "FROM node:18.0.0\n",
        "frontend/Dockerfile.production" => "FROM --platform=linux/x86_64 node:24-slim\n",
        "frontend/app/package-lock.json" => "{}", "Dockerfile" => "FROM ruby:3.2\n",
        ".github/workflows/f.yml" => <<~YML, ".github/workflows/s.yml" => <<~YML2 }.each do |path, text|
          on: pull_request
          jobs:
            test:
              defaults: { run: { working-directory: frontend/app } }
              steps: [{ uses: actions/setup-node@v7, with: { node-version: 20.1.0 } }]
        YML
          on: pull_request
          jobs:
            test:
              defaults: { run: { working-directory: socket } }
              steps: [{ uses: actions/setup-node@v7, with: { node-version: 18.0.0 } }]
        YML2
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), text)
      end
      assert_equal({ "21.5.0" => ["frontend/Dockerfile"], "24" => ["frontend/Dockerfile.production"], "20.1.0" => [".github/workflows/f.yml"] },
                   NodeEngines.node_versions(root, "frontend/app"))
    end
  end

  def pkg(version, range = nil, **extra) = { "version" => version, "engines" => (range && { "node" => range }) }.merge(extra.transform_keys(&:to_s)).compact

  BASE = { "packages" => { "" => {}, "node_modules/old" => { "version" => "1.0.0", "engines" => { "node" => ">=22" } } } }.freeze

  def head
    { "packages" => { "" => { "engines" => { "node" => ">=99" } }, "node_modules/old" => pkg("1.0.0", ">=22"),
                      "node_modules/@x/direct" => pkg("8.0.0", ">=22"), "node_modules/fine" => pkg("2.0.0", ">=20"),
                      "node_modules/free" => pkg("3.0.0"), "node_modules/a/node_modules/deep" => pkg("5.0.0", ">=24"),
                      "node_modules/mac-only" => pkg("5.0.0", ">=24", os: ["darwin"]) } }
  end

  UPDATES = [{ name: "@x/direct" }, { name: "fine" }, { name: "free" }, { name: "not-npm" }].freeze

  def test_check_separates_the_updates_from_what_they_bring_in
    r = NodeEngines.check("frontend/app", { "21.5.0" => ["frontend/Dockerfile"] }, BASE, head, UPDATES)
    assert_equal [["@x/direct", false], ["fine", true], ["free", true]], r["updates"].map { |u| [u["name"], u["ok"]] }
    assert_equal ["deep"], r["indirect"].map { |u| u["name"] }, "old was there before; mac-only never runs on Linux"
  end

  def test_check_fails_an_update_when_any_declared_node_is_outside
    r = NodeEngines.check("d", { "22.1.0" => ["a"], "21.5.0" => ["b"] }, BASE, head, [{ name: "@x/direct" }])
    assert_equal false, r["updates"][0]["ok"]
  end

  # 2026-12-28: "24" was passed to semver as it is, and every range was called outside (#179, #186).
  def test_check_takes_a_version_without_minor_or_patch_as_the_newest_one
    { "24" => true, "24.3" => true, "20" => false }.each do |version, ok|
      r = NodeEngines.check("api", { version => ["a"] }, BASE, head, [{ name: "@x/direct" }])
      assert_equal ok, r["updates"][0]["ok"], version
      assert_equal({ version => ["a"] }, r["node"], "the comment shows what the file says")
    end
  end

  def test_check_says_unknown_when_a_node_version_cannot_be_read
    assert_equal true, NodeEngines.check("d", { "lts/*" => ["a"], "24.1.0" => ["b"] }, BASE, head, UPDATES)["unknown"]
  end

  def test_check_says_unknown_when_no_node_version_is_declared
    r = NodeEngines.check("d", {}, BASE, head, UPDATES)
    assert_equal true, r["unknown"]
  end

  def test_render_states_the_verdicts
    r = NodeEngines.check("frontend/app", { "21.5.0" => ["frontend/Dockerfile"] }, BASE, head, UPDATES)
    out = NodeEngines.render([r])
    assert_includes out, "21.5.0（`frontend/Dockerfile`）"
    assert_includes out, "- 範囲の外: `@x/direct` 8.0.0（`>=22`）"
    assert_includes out, "- 範囲の中: `fine` 2.0.0（`>=20`）"
    assert_includes out, "- 指定なし: `free` 3.0.0"
    assert_includes out, "- 間接の依存で範囲の外: `deep` 5.0.0（`>=24`）"
  end
end
