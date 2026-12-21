# 2026-12-18: comments asked people to read release notes and to check whether CI ran.
# The workflow now gathers both before Claude starts, so Claude can check them itself.
require "minitest/autorun"
require_relative "../pr_context"

class PrContextTest < Minitest::Test
  SINGLE = <<~MD.freeze
    Bumps [actions/setup-node](https://github.com/actions/setup-node) from 4 to 7.
    <p><em>Sourced from <a href="https://github.com/actions/setup-node/releases">releases</a>.</em></p>
  MD

  GROUP = <<~MD.freeze
    Bumps the backend-minor-and-patch group with 2 updates in the /backend directory:
    Updates `mysql2` from 0.5.6 to 0.5.7
    <a href="https://github.com/brianmario/mysql2/releases">mysql2's releases</a>
    Updates `bcrypt` from 3.1.20 to 3.1.22
    <a href="https://github.com/bcrypt-ruby/bcrypt-ruby/compare/v3.1.21...v3.1.22">compare</a>
  MD

  def test_parse_updates_single
    assert_equal [{ name: "actions/setup-node", from: "4", to: "7", repo: "actions/setup-node" }],
                 PrContext.parse_updates(SINGLE)
  end

  def test_parse_updates_group_takes_the_repo_from_each_section
    assert_equal [
      { name: "mysql2", from: "0.5.6", to: "0.5.7", repo: "brianmario/mysql2" },
      { name: "bcrypt", from: "3.1.20", to: "3.1.22", repo: "bcrypt-ruby/bcrypt-ruby" }
    ], PrContext.parse_updates(GROUP)
  end

  def test_parse_updates_without_a_github_link_has_nil_repo
    assert_nil PrContext.parse_updates("Updates `x` from 1.0 to 1.1\nno link")[0][:repo]
  end

  def rel(tag, body = "notes #{tag}", prerelease: false) = { "tag_name" => tag, "body" => body, "prerelease" => prerelease }

  def test_select_releases_keeps_versions_after_from_up_to_to
    releases = [rel("v7.0.0"), rel("v6.5.0"), rel("v5.0.0"), rel("v4.4.0"), rel("v4.0.0"), rel("v8.0.0")]
    tags = PrContext.select_releases(releases, from: "4", to: "7").map { |r| r["tag_name"] }
    assert_equal %w[v4.4.0 v5.0.0 v6.5.0 v7.0.0], tags
  end

  def test_select_releases_skips_prereleases_and_tags_without_numbers
    releases = [rel("v5.0.0-beta.1", prerelease: true), rel("latest"), rel("v5.0.0")]
    assert_equal ["v5.0.0"], PrContext.select_releases(releases, from: "4", to: "7").map { |r| r["tag_name"] }
  end

  WORKFLOWS = {
    "backend_test.yml" => { "name" => "Backend Test",
                            "on" => { "pull_request" => { "branches" => ["develop"], "paths" => ["backend/**"] } },
                            "jobs" => { "test" => { "steps" => [{ "name" => "Rubocop", "run" => "bundle exec rubocop" }] } } },
    "frontend_test.yml" => { "name" => "Frontend Test",
                             "on" => { "pull_request" => { "branches" => ["develop"], "paths" => ["frontend/**"] } },
                             "jobs" => { "test" => { "steps" => [{ "run" => "npm run build" }] } } },
    "deploy.yml" => { "name" => "Deploy", "on" => { "push" => { "branches" => ["main"] } }, "jobs" => {} }
  }.freeze

  def test_ci_runs_lists_only_workflows_whose_paths_match
    runs = PrContext.ci_runs(WORKFLOWS, ["backend/Gemfile.lock"], base: "develop")
    assert_equal ["Backend Test"], runs.map { |r| r[:name] }
    assert_equal ["Rubocop: bundle exec rubocop"], runs[0][:commands]
  end

  def test_ci_runs_treats_missing_paths_as_every_file
    wf = { "all.yml" => { "name" => "All", "on" => { "pull_request" => nil }, "jobs" => {} } }
    assert_equal ["All"], PrContext.ci_runs(wf, ["x"], base: "develop").map { |r| r[:name] }
  end

  def test_ci_runs_handles_yaml_on_parsed_as_true
    wf = { "t.yml" => { "name" => "T", true => { "pull_request" => { "paths" => ["frontend/**"] } }, "jobs" => {} } }
    assert_equal ["T"], PrContext.ci_runs(wf, ["frontend/app/package.json"], base: "develop").map { |r| r[:name] }
  end

  # 2026-12-18: #131 (11 updates) had a truncated body, so 3 updates had no release notes.
  def test_truncation_notice_when_the_body_lists_fewer_updates_than_the_header
    body = GROUP.sub("2 updates", "3 updates") + "\n_Description has been truncated_"
    out = PrContext.truncation_notice(body, PrContext.parse_updates(body))
    assert_includes out, "3件のうち2件"
    assert_includes out, "mysql2"
  end

  def test_no_truncation_notice_when_complete
    assert_nil PrContext.truncation_notice(GROUP, PrContext.parse_updates(GROUP))
  end

  def test_majors_are_updates_whose_first_number_changes
    updates = [["a", "6.4.5", "8.0.0"], ["b", "1.0.0", "1.9.0"], ["c", "v4", "v7"], ["d", "0.5.6", "0.6.0"], ["e", "abc", "def"]]
    updates = updates.map { |n, f, t| { name: n, from: f, to: t } }
    assert_equal %w[a c], PrContext.majors(updates).map { |u| u[:name] }
  end

  # 2026-12-21: notes were cut at 4,000 characters each, so Claude could not read Sentry's majors (#130).
  # Every release is now a whole file, and an index says which ones to read first.
  UPDATE = { name: "@sentry/nextjs", from: "7.1.0", to: "9.1.0", repo: "getsentry/sentry-javascript" }.freeze

  def test_note_files_keep_each_release_whole
    files = PrContext.note_files(UPDATE, [rel("8.0.0", "x" * 50_000)], {}, {})
    assert_equal 50_000, files.fetch("releases/8.0.0.md").count("x")
  end

  def test_index_puts_majors_first_then_releases_that_mention_breaking_changes
    releases = [rel("7.2.0", "small fix"), rel("8.0.0"), rel("8.1.0", "### Breaking Changes\n- gone"), rel("9.0.0")]
    index = PrContext.note_files(UPDATE, releases, {}, {}).fetch("INDEX.md")
    order = index.scan(%r{releases/([\d.]+)\.md}).flatten
    assert_equal %w[8.0.0 9.0.0 8.1.0 7.2.0], order
    assert_match(%r{releases/8\.0\.0\.md.*major}, index)
    assert_match(%r{releases/8\.1\.0\.md.*破壊的変更の記載あり}, index)
    refute_match(%r{releases/7\.2\.0\.md.*(major|破壊的変更)}, index)
  end

  def test_index_lists_changelogs_and_guides_and_says_what_is_missing
    files = PrContext.note_files(UPDATE, [], { "CHANGELOG.md" => "## 8.0.0\nnew\n## 7.1.0\nold\n" }, { "docs/migration/v7-to-v8.md" => "guide" })
    assert_equal "## 8.0.0\nnew\n", files.fetch("changelog/CHANGELOG.md")
    assert_equal "guide", files.fetch("guides/docs_migration_v7-to-v8.md")
    index = files.fetch("INDEX.md")
    assert_includes index, "GitHubのリリース: この範囲のものは見つからなかった"
    assert_includes index, "changelog/CHANGELOG.md"
    assert_includes index, "guides/docs_migration_v7-to-v8.md"
    assert_includes PrContext.note_files(UPDATE, [], {}, {}).fetch("INDEX.md"), "移行ガイド: 見つからなかった"
  end

  def test_note_files_never_leave_their_directory
    files = PrContext.note_files(UPDATE, [rel("../../8.0.0")], {}, { "../x.md" => "g" })
    files.each_key { |f| refute_includes f, ".." }
  end

  def test_changelog_range_reads_markdown_headings
    text = "# Changelog\n## [Unreleased]\nu\n## [3.0.0](http://x) (2025-01-01)\nthree\n### Added\n- a\n## v2.0.2 / 2024\ntwo\n"
    assert_equal "## [3.0.0](http://x) (2025-01-01)\nthree\n### Added\n- a\n", PrContext.changelog_range(text, from: "2.0.2", to: "3.0.0")
  end

  def test_changelog_range_reads_plain_version_lines
    text = "3.1.22 Mar 18 2026\n  - fix\n\n3.1.21 Dec 31 2025\n  - constant time\n\n3.1.20 Nov 17 2023\n  - old\n"
    assert_equal text.split("3.1.20").first, PrContext.changelog_range(text, from: "3.1.20", to: "3.1.22")
  end

  def test_changelog_range_is_nil_when_no_version_is_in_the_range
    assert_nil PrContext.changelog_range("## 1.0.0\nx\n", from: "2.0.0", to: "3.0.0")
    assert_nil PrContext.changelog_range("no versions here", from: "2.0.0", to: "3.0.0")
  end

  def test_pick_docs_separates_changelogs_from_migration_guides
    paths = %w[CHANGELOG.md Changelog.md NEWS.md UPGRADING.md MIGRATION.md README.md release-please-config.json CHANGELOG docs/migration/v8-to-v9.md docs/upgrade.md docs/logo.png]
    changelogs, guides = PrContext.pick_docs(paths)
    assert_equal %w[CHANGELOG.md Changelog.md NEWS.md CHANGELOG], changelogs
    assert_equal %w[UPGRADING.md MIGRATION.md docs/migration/v8-to-v9.md docs/upgrade.md], guides
  end
end
