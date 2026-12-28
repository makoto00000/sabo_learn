# 2026-12-24: errors saved by error-receiver become issues without a person or an AI in between, on a public
# repository. This script alone decides what may be shown, so every way of being wrong ends in "not filed".
require "minitest/autorun"
require "json"
require_relative "../error_issues"

class ErrorIssuesTest < Minitest::Test
  BOT = "github-actions[bot]".freeze
  SHA = "d" * 40
  OLD = "a" * 40

  # Stands in for GitHub and git: remembers what was created.
  class FakeRepo
    attr_reader :issues, :created

    def initialize(issues)
      @issues = issues
      @created = []
    end

    def exist?(file) = %w[backend/app/models/music.rb backend/app/controllers/api/v1/users_controller.rb api/src/shop.ts api/src/login.ts].include?(file)
    def in_history?(commit) = commit == OLD
    def permalink(file, line, commit) = "https://example.test/#{commit || SHA}/#{file}#L#{line}"

    def create_issue(title, body)
      @created << [title, body]
      100 + @created.size
    end
  end

  def error(changes = {})
    { "app" => "backend", "error_class" => "NoMethodError", "file" => "app/models/music.rb", "line" => 12, "method" => "as_json",
      "route" => "GET /api/v1/musics", "detail" => "undefined method title for nil", "commit_sha" => OLD, "count" => 10,
      "first_seen" => "2026-12-23T01:00:00Z", "last_seen" => "2026-12-23T02:00:00Z" }.merge(changes)
  end

  def issue(number, err, changes = {})
    { "number" => number, "state" => "open", "user" => { "login" => BOT }, "labels" => [{ "name" => "error-found" }],
      "body" => ErrorIssues.marker(err), "closed_at" => nil }.merge(changes)
  end

  def file(errors, issues = [])
    @repo = FakeRepo.new(issues)
    ErrorIssues.file(errors, @repo)
  end

  def test_a_new_error_becomes_an_issue
    assert_equal [101], file([error])[:created].map { |c| c[:number] }
    title, body = @repo.created.first
    assert_equal "backendでNoMethodErrorが起きている（app/models/music.rb の as_json）", title
    ["https://example.test/#{OLD}/backend/app/models/music.rb#L12", "GET /api/v1/musics", "undefined method title for nil",
     "10回", "2026-12-23T01:00:00Z", "2026-12-23T02:00:00Z"].each { |text| assert_includes body, text }
  end

  # What the Worker in api/ sends (api/src/report.ts)
  def api_error(changes = {})
    error("app" => "api", "error_class" => "TypeError", "file" => "src/shop.ts", "line" => 7, "method" => "<anonymous>",
          "detail" => "Cannot read properties of undefined").merge(changes)
  end

  def test_an_error_of_the_api_becomes_an_issue
    file([api_error])
    title, body = @repo.created.first
    assert_equal "apiでTypeErrorが起きている（src/shop.ts の <anonymous>）", title
    ["https://example.test/#{OLD}/api/src/shop.ts#L7", "Cannot read properties of undefined"].each { |text| assert_includes body, text }
  end

  def test_an_error_in_the_login_of_the_api_is_only_counted
    result = file([api_error("file" => "src/login.ts", "route" => nil)])
    assert_empty @repo.created
    assert_equal 1, result[:sensitive]
  end

  def test_optional_values_may_be_missing
    file([error("route" => nil, "detail" => nil, "commit_sha" => nil)])
    body = @repo.created.first.last
    assert_includes body, "https://example.test/#{SHA}/"
    refute_match(/経路|内容/, body)
  end

  # Anyone can push a commit to a fork, and GitHub shows it under this repository's address.
  def test_a_commit_that_is_not_in_our_history_is_not_linked
    file([error("commit_sha" => "b" * 40)])
    refute_includes @repo.created.first.last, "b" * 40
  end

  def test_the_same_error_is_not_filed_twice
    result = file([error("line" => 99, "count" => 50)], [issue(7, error)])
    assert_empty @repo.created
    assert_equal 1, result[:known]
  end

  def test_errors_are_told_apart_by_app_class_file_and_method
    refute_equal ErrorIssues.key(error), ErrorIssues.key(error("method" => "other"))
    refute_equal ErrorIssues.key(error), ErrorIssues.key(error("error_class" => "TypeError"))
    refute_equal ErrorIssues.key(error), ErrorIssues.key(error("file" => "app/models/user.rb"))
  end

  # Anyone can write a marker into an issue on a public repository, to keep an error from being filed.
  def test_a_marker_in_someone_elses_issue_does_not_count
    file([error], [issue(7, error, "user" => { "login" => "stranger" })])
    assert_equal 1, @repo.created.size
  end

  def test_a_closed_issue_is_not_filed_again_but_is_reported_when_the_error_came_back
    closed = { "state" => "closed", "closed_at" => "2026-12-23T01:30:00Z" }
    assert_equal [7], file([error], [issue(7, error, closed)])[:back]
    assert_empty @repo.created
    result = file([error("last_seen" => "2026-12-23T01:20:00Z")], [issue(7, error, closed)])
    assert_equal [[], 1], [result[:back], result[:known]]
    assert_empty @repo.created
  end

  def test_an_open_issue_counts_before_a_closed_one
    closed = issue(7, error, "state" => "closed", "closed_at" => "2026-12-23T01:30:00Z")
    assert_empty file([error], [closed, issue(8, error)])[:back]
    assert_empty file([error], [issue(8, error), closed])[:back]
  end

  def test_what_touches_login_or_permissions_is_only_counted
    [{ "file" => "app/controllers/api/v1/users_controller.rb" }, { "route" => "POST /api/v1/google_login" },
     { "error_class" => "ActionController::InvalidAuthenticityToken" }, { "method" => "reset_password" },
     { "detail" => "undefined method token for nil" }].each do |changes|
      result = file([error(changes)])
      assert_empty @repo.created, changes
      assert_equal 1, result[:sensitive], changes
      refute_match(/#{Regexp.escape(changes.values.first)}/, ErrorIssues.summary(result, 1, post: true))
    end
  end

  def test_values_out_of_form_are_not_filed_and_not_shown
    bad = [error("app" => "other"), error("file" => "app/models/gone.rb"), error("file" => "app/../app/models/music.rb"),
           error("method" => "a\n@someone"), error("detail" => "x" * 201), error("detail" => 5), error("line" => "12"), error("line" => 0),
           error("count" => nil), error("last_seen" => "yesterday"), error("commit_sha" => "main"), error("message" => "taro@example.com"),
           error.reject { |k, _| k == "method" }, error("error_class" => ""), "text", nil]
    bad.each do |err|
      result = file([err])
      assert_empty @repo.created, err.inspect
      assert_equal 1, result[:invalid], err.inspect
    end
  end

  def test_a_value_cannot_get_out_of_its_block
    file([error("method" => "`", "detail" => "undefined method ``` for nil")])
    title, body = @repo.created.first
    assert_includes body, "\n````\n"
    assert_includes title, "`"
    assert_equal 1, body.scan("<!--").size
  end

  def test_three_at_a_time_the_most_frequent_first
    errors = (1..5).map { |i| error("method" => "m#{i}", "count" => i) }
    result = file(errors)
    assert_equal %w[m5 m4 m3], @repo.created.map { |t, _| t[/m\d/] }
    assert_equal 2, result[:skipped]
  end

  def test_it_stops_at_ten_open_issues
    open = (1..9).map { |i| issue(i, error("method" => "x#{i}")) }
    result = file([error("method" => "a"), error("method" => "b")], open)
    assert_equal [1, 1], [@repo.created.size, result[:skipped]]
  end

  def test_closed_issues_do_not_use_up_the_limit
    closed = (1..10).map { |i| issue(i, error("method" => "x#{i}"), "state" => "closed", "closed_at" => "2026-12-23T01:30:00Z") }
    file([error], closed)
    assert_equal 1, @repo.created.size
  end

  def test_the_answer_must_be_a_list
    assert_equal [2, [error]], ErrorIssues.read(JSON.generate("total" => 2, "errors" => [error]))
    ["<html>taro@example.com", "[]", "{}", '{"total":1,"errors":{}}', '{"total":"1","errors":[]}'].each do |text|
      assert_nil ErrorIssues.read(text), text
    end
  end

  def test_the_summary_says_when_the_list_was_cut
    result = file([error])
    assert_match(/501.*1件だけ/, ErrorIssues.summary(result, 501, post: true))
    refute_match(/だけ/, ErrorIssues.summary(result, 1, post: true))
  end

  def test_a_trial_says_that_nothing_was_filed
    assert_match(/試し/, ErrorIssues.summary(file([error]), 1, post: false))
  end
end
