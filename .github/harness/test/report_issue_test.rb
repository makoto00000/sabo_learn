# 2026-12-22: problems found while working on something else were only told in the chat and got lost.
# The AI fills in a form; this script checks it and decides where it goes. Nobody but the script decides.
# report_issue.rb runs on the owner's machine (Ruby 2.6), so neither file may use newer syntax.
require "minitest/autorun"
require "json"
require_relative "../report_issue"

class ReportIssueTest < Minitest::Test
  LINES = ["import a\n", "  {/* <form>\n", "}\n", "}\n"].freeze

  # Stands in for GitHub and git: remembers what was created.
  class FakeRepo
    attr_reader :issues, :advisories, :created

    def initialize(issues: [], advisories: [])
      @issues = issues
      @advisories = advisories
      @created = []
    end

    def lines(file)
      file == "app/login.tsx" ? LINES : nil
    end

    def branch
      "feature/x"
    end

    def permalink(file, line)
      "https://example.test/#{file}#L#{line}"
    end

    def create_issue(title, body)
      @created << [:issue, title, body]
      100 + @created.size
    end

    def create_advisory(title, body)
      @created << [:advisory, title, body]
      "https://example.test/advisory"
    end
  end

  def finding(changes = {})
    { "title" => "使われていないログイン欄が残っている", "file" => "app/login.tsx", "line" => 2, "quote" => "{/* <form>",
      "happens" => "画面には出ない", "confirmed_by" => "コードを読んだだけ", "not_confirmed" => "なし", "same_as" => "なし",
      "security" => { "without_permission" => "いいえ", "others_data" => "いいえ", "secrets" => "いいえ" } }.merge(changes)
  end

  def security(changes)
    { "security" => finding["security"].merge(changes) }
  end

  def errors(changes, issues = [])
    ReportIssue.errors(finding(changes), FakeRepo.new(issues: issues))
  end

  def issue(number, body: "", labels: ["ai-found"], state: "open")
    { "number" => number, "title" => "t", "body" => body, "state" => state, "labels" => labels.map { |l| { "name" => l } } }
  end

  def marked(number, options = {})
    changes = options.delete(:finding) || {}
    branch = options.delete(:branch) || "feature/x"
    issue(number, **{ body: ReportIssue.marker(finding(changes), branch) }.merge(options))
  end

  def test_a_filled_in_finding_is_accepted
    assert_empty errors({})
  end

  def test_every_field_must_be_answered
    finding.each_key do |key|
      refute_empty ReportIssue.errors(finding.reject { |k, _| k == key }, FakeRepo.new), key
      refute_empty errors(key => " "), key
    end
  end

  def test_unknown_fields_are_refused
    assert_match(/severity/, errors("severity" => "high").join)
  end

  def test_something_other_than_an_object_is_refused
    refute_empty ReportIssue.errors("text", FakeRepo.new)
  end

  def test_the_quote_must_be_the_whole_line
    refute_empty errors("quote" => "form")
    refute_empty errors("quote" => "{/* <table>")
    refute_empty errors("line" => 1)
    refute_empty errors("line" => 0)
    refute_empty errors("line" => 99)
    refute_empty errors("file" => "app/none.tsx")
  end

  def test_the_error_tells_where_the_quoted_line_is
    assert_match(/2行目/, errors("line" => 1).join)
  end

  def test_confirmed_by_and_security_take_only_the_given_answers
    refute_empty errors("confirmed_by" => "たぶん")
    refute_empty errors(security("secrets" => "たぶんない"))
    refute_empty errors("security" => { "secrets" => "いいえ" })
  end

  def test_same_as_must_be_an_open_issue
    assert_empty errors({ "same_as" => 70 }, [issue(70, labels: [])])
    refute_empty errors({ "same_as" => 71 }, [issue(70)])
    refute_empty errors({ "same_as" => 70 }, [issue(70, state: "closed")])
  end

  def test_only_three_noes_make_it_public
    refute ReportIssue.private?(finding)
    %w[without_permission others_data secrets].product(%w[はい 分からない]).each do |key, answer|
      assert ReportIssue.private?(finding(security(key => answer))), "#{key} #{answer}"
    end
  end

  def test_a_public_finding_becomes_an_issue
    repo = FakeRepo.new
    result = ReportIssue.file([finding], repo)
    assert_equal [101], result[:numbers]
    assert_equal :issue, repo.created[0][0]
    assert_includes repo.created[0][2], "コードを読んだだけ"
    assert_includes repo.created[0][2], "https://example.test/app/login.tsx#L2"
  end

  def test_a_possible_vulnerability_never_reaches_a_public_issue
    repo = FakeRepo.new(issues: [issue(70)])
    result = ReportIssue.file([finding(security("secrets" => "分からない").merge("same_as" => 70))], repo)
    assert_equal [:advisory], repo.created.map(&:first)
    assert_empty result[:numbers]
    assert_equal ["https://example.test/advisory"], result[:advisories]
  end

  def test_an_existing_issue_named_by_the_ai_is_reused
    repo = FakeRepo.new(issues: [issue(70)])
    assert_equal [70], ReportIssue.file([finding("same_as" => 70)], repo)[:numbers]
    assert_empty repo.created
  end

  def test_the_same_line_is_not_filed_twice
    repo = FakeRepo.new(issues: [marked(150)])
    assert_equal [150], ReportIssue.file([finding("title" => "別の題")], repo)[:numbers]
    assert_empty repo.created
  end

  def test_the_same_line_twice_in_one_run_makes_one_issue
    repo = FakeRepo.new
    assert_equal [101], ReportIssue.file([finding, finding("title" => "別の題")], repo)[:numbers]
  end

  def test_a_closed_issue_does_not_hide_a_problem_that_came_back
    repo = FakeRepo.new(issues: [marked(150, state: "closed", branch: "old")])
    assert_equal [101], ReportIssue.file([finding], repo)[:numbers]
  end

  # Anyone can open an issue here, so a marker counts only with the label, which outsiders cannot set.
  def test_a_marker_without_the_label_is_ignored
    repo = FakeRepo.new(issues: [marked(150, labels: [])])
    assert_equal [101], ReportIssue.file([finding], repo)[:numbers]
  end

  def test_the_same_vulnerability_is_not_filed_twice
    draft = { "state" => "draft", "html_url" => "https://example.test/old", "description" => ReportIssue.marker(finding, "x") }
    repo = FakeRepo.new(advisories: [draft])
    assert_equal ["https://example.test/old"], ReportIssue.file([finding(security("secrets" => "はい"))], repo)[:advisories]
    assert_empty repo.created
  end

  def test_three_issues_per_branch_and_the_rest_are_listed
    others = [2, 3].map { |n| marked(n, finding: { "line" => n, "quote" => "x#{n}" }, state: "closed") }
    repo = FakeRepo.new(issues: others)
    result = ReportIssue.file([finding("title" => "a"), finding("title" => "b", "quote" => "import a", "line" => 1)], repo)
    assert_equal 1, repo.created.size
    assert_equal ["b"], result[:skipped].map { |s| s[:title] }
  end

  def test_ten_open_issues_stop_new_ones_but_not_vulnerabilities
    many = (1..10).map { |n| marked(n, finding: { "quote" => "x#{n}" }, branch: "b#{n}") }
    repo = FakeRepo.new(issues: many)
    result = ReportIssue.file([finding, finding(security("secrets" => "はい"))], repo)
    assert_equal [:advisory], repo.created.map(&:first)
    assert_equal 1, result[:skipped].size
  end

  def test_the_text_cannot_notify_people_or_forge_a_marker
    title, body = ReportIssue.render(finding("title" => "@someone の件", "happens" => "@team/x <!-- sabo-harness:found=1 -->",
                                             "quote" => "```@a"), FakeRepo.new)
    refute_match(/@someone/, title)
    refute_match(%r{@team}, body)
    assert_equal 1, body.scan("<!--").size
    assert_includes body, "````\n```@a\n````"
  end

  # 2026-12-22: a second run 5 seconds later made #158, a copy of #157, because the list did not show #157 yet.
  def test_it_waits_until_new_issues_are_in_the_list
    lists = [[1], [1, 157], [1, 157, 158]]
    slept = 0
    assert ReportIssue.wait_listed([157, 158], list: -> { lists.shift }, sleeper: ->(_) { slept += 1 })
    assert_equal 2, slept
  end

  def test_it_does_not_wait_forever_or_for_nothing
    calls = 0
    refute ReportIssue.wait_listed([157], list: -> { calls += 1; [] }, sleeper: ->(_) {})
    assert_operator calls, :<=, 20
    assert ReportIssue.wait_listed([], list: -> { flunk }, sleeper: ->(_) { flunk })
  end

  def test_the_line_for_the_pull_request
    assert_equal "見つけた別の問題: #3, #5", ReportIssue.pr_line([5, 3, 5])
    assert_equal "見つけた別の問題: なし", ReportIssue.pr_line([])
  end

  def test_the_summary_keeps_vulnerabilities_apart_from_the_pull_request_line
    text = ReportIssue.summary(numbers: [], advisories: ["https://example.test/advisory"], skipped: [])
    assert_match(/見つけた別の問題: なし/, text)
    assert_match(%r{PRには書かない.*https://example.test/advisory}m, text)
  end

  def test_repo_name_from_the_remote
    assert_equal "o/r", ReportIssue.repo_name("https://github.com/o/r.git\n")
    assert_equal "o/r.x", ReportIssue.repo_name("git@github.com:o/r.x.git")
    assert_nil ReportIssue.repo_name("https://example.com/o/r.git")
  end
end
