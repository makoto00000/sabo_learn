require "minitest/autorun"
require_relative "../dependabot_comment"

class DependabotCommentTest < Minitest::Test
  DATA = {
    "summary" => "railsを7.1.3から7.1.5に上げる", "risk" => "low",
    "breaking_changes" => ["非推奨の警告が増える"],
    "usages" => [{ "path" => "backend/Gemfile", "note" => "直接の依存" }],
    "manual_checks" => ["ログインできるか"]
  }.freeze

  def test_render_starts_with_marker
    assert DependabotComment.render(DATA, run_url: "u").start_with?(DependabotComment::MARKER)
  end

  def test_render_includes_fixed_headings_and_values
    body = DependabotComment.render(DATA, run_url: "u")
    ["## 概要", "## 危険度", "## 破壊的変更", "## 使っている箇所", "## 人が確かめること"].each { |h| assert_includes body, h }
    assert_includes body, "low"
    assert_includes body, "`backend/Gemfile`"
  end

  def test_render_empty_lists
    body = DependabotComment.render(DATA.merge("breaking_changes" => [], "usages" => []), run_url: "u")
    assert_equal 2, body.scan("なし").size
  end

  def test_render_failure
    body = DependabotComment.render(nil, run_url: "https://example/run/1")
    assert body.start_with?(DependabotComment::MARKER)
    assert_includes body, "AIの調査に失敗した"
    assert_includes body, "https://example/run/1"
  end

  def test_find_comment_id_returns_bot_comment
    comments = [{ "id" => 1, "user" => { "login" => "github-actions[bot]" }, "body" => "#{DependabotComment::MARKER}\nold" }]
    assert_equal 1, DependabotComment.find_comment_id(comments)
  end

  def test_find_comment_id_nil_when_absent
    assert_nil DependabotComment.find_comment_id([])
  end

  def test_find_comment_id_ignores_other_authors
    comments = [{ "id" => 2, "user" => { "login" => "someone" }, "body" => DependabotComment::MARKER }]
    assert_nil DependabotComment.find_comment_id(comments)
  end
end
