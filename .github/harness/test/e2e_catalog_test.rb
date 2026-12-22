# 2026-12-22: screen checks stopped nearly every auto-merge (#154). Claude now names the E2E test that
# covers each check. It can only choose from the tests that exist.
require "minitest/autorun"
require "json"
require "tmpdir"
require "open3"
require "yaml"
require_relative "../e2e_catalog"

class E2eCatalogTest < Minitest::Test
  ROOT = File.expand_path("../../..", __dir__)

  def titles(source)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "a.spec.ts"), source)
      E2eCatalog.titles(dir)
    end
  end

  def test_titles_come_from_the_spec_files
    assert_equal ["LP: a", "ホーム: b"], titles(%(test("LP: a", async () => {});\ntest('ホーム: b', async () => {});\n))
  end

  def test_tests_that_do_not_run_are_not_offered
    assert_empty titles(%(test.skip("x", async () => {});\ntest.fixme("y", async () => {});\n// test("z", async () => {});\n))
  end

  def test_no_specs_means_no_titles
    assert_empty E2eCatalog.titles("/nonexistent")
  end

  # A test written in another style would silently be missing from the list.
  def test_every_real_test_is_found
    specs = Dir[File.join(ROOT, E2eCatalog::DIR, "*.spec.ts")]
    refute_empty specs
    assert_equal specs.sum { |f| File.read(f).scan(/^\s*test\(/).size }, E2eCatalog.titles.size
    assert_equal E2eCatalog.titles.uniq, E2eCatalog.titles
  end

  def test_the_schema_offers_the_titles_and_none
    schema = JSON.parse(File.read(File.join(ROOT, ".github/harness/dependabot_pr_comment.schema.json")))
    out = E2eCatalog.schema(schema, ["LP: a"])
    assert_equal ["LP: a", "なし"], out.dig("properties", "screen_checks", "items", "properties", "e2e", "enum")
    assert_includes out.dig("properties", "screen_checks", "items", "required"), "e2e"
  end

  # The schema is passed inside single quotes in claude_args.
  def test_a_title_that_would_break_the_arguments_is_refused
    assert_raises(ArgumentError) { E2eCatalog.schema({}, ["it's"]) }
  end

  def test_the_ci_name_matches_the_workflow
    assert_equal E2eCatalog::CI_NAME, YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/e2e_test.yml")))["name"]
  end

  def test_the_command_prints_the_schema_on_one_line
    out, status = Open3.capture2("ruby", File.expand_path("../e2e_catalog.rb", __dir__), chdir: ROOT)
    assert status.success?
    assert_equal 1, out.lines.size
    assert_equal E2eCatalog.titles + ["なし"], JSON.parse(out).dig("properties", "screen_checks", "items", "properties", "e2e", "enum")
  end
end
