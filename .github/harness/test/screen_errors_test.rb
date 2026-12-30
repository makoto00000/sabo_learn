# 2026-12-30: errors of the screens come from browsers, so anyone who logged in can make one up. Everything that is shown
# must come from our own repository: a place that does not lead there is only counted.
require "minitest/autorun"
require "json"
require "tmpdir"
require_relative "../error_issues"

class ScreenErrorsTest < Minitest::Test
  OLD = "a" * 40
  NEWER = "b" * 40
  PAGE = "frontend/app/src/app/page.tsx".freeze

  # Stands in for GitHub and git. The built file index-N.js line 1 column C is line C of the page; other.js is a library.
  class FakeRepo
    attr_reader :issues, :created, :asked

    def initialize(maps: [OLD, NEWER], issues: [])
      @maps = maps
      @issues = issues
      @created = []
      @asked = []
    end

    def in_history?(commit) = [OLD, NEWER].include?(commit)
    def exist?(file) = file == PAGE
    def permalink(file, line, commit) = "https://example.test/#{commit}/#{file}#L#{line}"

    def lead_back(commit, places)
      @asked << commit
      return unless @maps.include?(commit)

      places.map { |file, _line, column| ["src/app/page.tsx", column] if file.start_with?("index") }
    end

    def line(commit, path, number)
      return unless path == PAGE

      # Two lines were added above in the newer version.
      ["  return <p>{user.name}</p>;", "  const token = 1;", "x" * 300][number - (commit == NEWER ? 12 : 10)]
    end

    def create_issue(title, body)
      @created << [title, body]
      100 + @created.size
    end
  end

  def error(changes = {})
    { "error_class" => "TypeError", "detail" => "Cannot read properties of null", "screen" => "/soloroom", "commit_sha" => OLD,
      "places" => [["other-a.js", 1, 5], ["index-a.js", 1, 10]], "count" => 2,
      "first_seen" => "2026-12-30T01:00:00Z", "last_seen" => "2026-12-30T02:00:00Z" }.merge(changes)
  end

  def file(errors, repo = FakeRepo.new)
    @repo = repo
    screens = ScreenErrors.locate(errors, repo)
    result = ErrorIssues.file([], repo, screens)
    @summary = ErrorIssues.summary(result, 0, 0, post: true)
    result
  end

  def test_a_new_error_becomes_an_issue_with_our_own_line
    file([error])
    title, body = @repo.created.first
    assert_equal "画面でTypeErrorが起きている（src/app/page.tsx）", title
    ["https://example.test/#{OLD}/#{PAGE}#L10", "画面: /soloroom", "コード: return <p>{user.name}</p>;", "内容: Cannot read properties of null", "2回"]
      .each { |text| assert_includes body, text }
    refute_includes body, "index-a.js"
  end

  # Each browser stops at another column, and each version has other files.
  def test_the_same_line_is_one_error_in_every_browser_and_version
    newer = error("commit_sha" => NEWER, "places" => [["index-b.js", 1, 12]], "count" => 5, "first_seen" => "2026-12-30T03:00:00Z", "last_seen" => "2026-12-30T04:00:00Z")
    file([error, newer])
    assert_equal 1, @repo.created.size
    body = @repo.created.first.last
    assert_includes body, "7回（最初は 2026-12-30T01:00:00Z、最後は 2026-12-30T04:00:00Z"
    assert_includes body, "https://example.test/#{NEWER}/#{PAGE}#L12"

    known = { "number" => 7, "state" => "open", "user" => { "login" => "github-actions[bot]" }, "labels" => [{ "name" => "error-found" }], "body" => body }
    assert_equal 1, file([error], FakeRepo.new(issues: [known]))[:known]
    assert_empty @repo.created
  end

  def test_an_error_of_react_says_that_only_the_component_is_known
    file([error("error_class" => "Error", "detail" => "Minified React error #130")])
    body = @repo.created.first.last
    assert_includes body, "https://react.dev/errors/130"
    assert_includes body, "部品"
    file([error])
    refute_includes @repo.created.first.last, "react.dev"
  end

  def test_an_error_without_a_place_is_only_counted
    lost = error("places" => [["other-a.js", 1, 5]], "detail" => "Minified React error #130")
    file([lost, lost.merge("places" => [["other-a.js", 1, 6]])])
    assert_empty @repo.created
    assert_match(/場所が分からない.*TypeError.*Minified React error #130.*\/soloroom.*4回/, @summary)
  end

  # A line that is not there, or a file that is not in that version
  def test_a_place_that_is_not_in_the_repository_is_no_place
    file([error("places" => [["index-a.js", 1, 999]])])
    assert_empty @repo.created
    assert_match(/場所が分からない/, @summary)
  end

  def test_without_a_source_map_nothing_is_filed
    file([error], FakeRepo.new(maps: []))
    assert_empty @repo.created
    assert_match(/source map.*1件/, @summary)
  end

  def test_a_commit_that_is_not_ours_is_not_even_asked_for
    result = file([error("commit_sha" => "c" * 40)])
    assert_equal [[], 1], [@repo.asked, result[:invalid]]
  end

  def test_what_touches_login_is_only_counted
    [error("screen" => "/login").merge("detail" => "session"), error("places" => [["index-a.js", 1, 11]])].each do |err|
      result = file([err])
      assert_empty @repo.created
      assert_equal 1, result[:sensitive]
    end
    file([error("detail" => "session", "places" => [["other-a.js", 1, 1]])])
    refute_includes @summary, "session"
    assert_match(/場所が分からず.*1件/, @summary)
  end

  def test_values_out_of_form_are_not_filed_and_not_shown
    [error("error_class" => "Run npx"), error("screen" => "/run-npx taro"), error("screen" => "a\nb"), error("detail" => "x" * 201), error("places" => []),
     error("places" => "index-a.js"), error("places" => [["index-a.js", 1]]), error("places" => [["../index-a.js", 1, 1]]), error("places" => [["index-a.js", 0, 1]]),
     error("places" => [["index-a.js", 1, "1"]]), error("commit_sha" => nil), error("count" => 0), error("last_seen" => "now"), error("message" => "npx"), "npx", nil].each do |err|
      result = file([err])
      assert_equal [[], 1], [@repo.created, result[:invalid]], err.inspect
      refute_match(/npx/i, @summary)
    end
  end

  def test_a_long_line_is_cut
    file([error("places" => [["index-a.js", 1, 12]])])
    assert_includes @repo.created.first.last, "コード: #{"x" * 200}\n"
  end

  def test_errors_of_the_api_and_the_screens_share_the_limit
    repo = FakeRepo.new
    screens = ScreenErrors.locate([error], repo)
    many = (1..4).map { |i| screens[:located].first.merge("code" => "line #{i}") }
    result = ErrorIssues.file([], repo, screens.merge(located: many))
    assert_equal [3, 1], [result[:created].size, result[:skipped]]
  end

  # The labels of issue_plan.rb need a method, which a screen does not have: the AI cannot start on these yet.
  def test_the_ai_does_not_start_on_them_yet
    file([error])
    issue = { "user" => { "login" => IssuePlan::BOT }, "labels" => [{ "name" => IssuePlan::FOUND }], "body" => @repo.created.first.last }
    assert_nil IssuePlan.error(issue)
  end

  def test_places_are_led_back_by_the_real_source_map
    Dir.mktmpdir do |dir|
      sources = %w[../../src/app/page.tsx ../../node_modules/react/index.js]
      File.write("#{dir}/index-a.js.map", JSON.generate("version" => 3, "sources" => sources, "names" => [], "mappings" => "AAEA,UCCA"))
      places = [["index-a.js", 1, 1], ["index-a.js", 1, 10], ["index-a.js", 1, 11], ["gone.js", 1, 1], ["../index-a.js", 1, 1]]
      page = ["src/app/page.tsx", 3]
      assert_equal [page, page, nil, nil, page], ScreenErrors.lead_back(dir, places)
    end
  end

  def test_the_summary_says_when_no_more_can_be_saved
    screens = ScreenErrors.locate([], FakeRepo.new)
    summary = ->(full) { ErrorIssues.summary(ErrorIssues.file([], FakeRepo.new, screens.merge(full: full)), 0, 0, post: true) }
    assert_match(/上限まで保存/, summary.(true))
    refute_match(/上限まで保存/, summary.(false))
  end
end
