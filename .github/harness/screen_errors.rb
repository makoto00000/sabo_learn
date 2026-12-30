# Finds where in the source an error of a screen happened, for error_issues.rb. A browser sends only numbers, and anyone who
# logged in can make them up. What is shown about the place comes from our own repository, so no text of theirs gets in.
require "json"
require "open3"

module ScreenErrors
  APP = "screens".freeze
  ROOT = "frontend/app/".freeze
  # Each version of the screens has its own source maps to download.
  MAX_COMMITS = 5
  MAX_CODE = 200
  # error-receiver/src/screen_error.ts has the lists of what a class, a detail, and a screen can be.
  TIME = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/
  COUNT = ->(v) { v.is_a?(Integer) && v.positive? }
  PLACE = ->(v) { v.is_a?(Array) && v.size == 3 && v[0].is_a?(String) && v[0].match?(/\A[\w-]{1,80}\.js\z/) && v.drop(1).all?(&COUNT) }
  FORMS = {
    "error_class" => /\A[A-Za-z]{1,40}\z/, "detail" => /\A[\w #]{1,60}\z/, "screen" => %r{\A/[a-z]{0,30}\z}, "commit_sha" => /\A\h{40}\z/,
    "places" => ->(v) { v.is_a?(Array) && v.size.between?(1, 10) && v.all?(&PLACE) }, "count" => COUNT, "first_seen" => TIME, "last_seen" => TIME
  }.freeze
  OPTIONAL = %w[detail screen].freeze
  SAME = %w[error_class file code].freeze

  module_function

  # located: in the form of the errors of the API, with "code" and "screen" in place of "method" and "route"
  # lost: errors that did not pass through our code. no_map: how many wait for a source map. invalid: how many are out of form
  def locate(errors, repo)
    valid, invalid = errors.partition { |e| valid?(e, repo) }
    commits = valid.sort_by { |e| e["last_seen"] }.reverse.map { |e| e["commit_sha"] }.uniq.first(MAX_COMMITS)
    result = { located: [], lost: [], no_map: 0, invalid: invalid.size, full: false }
    valid.group_by { |e| e["commit_sha"] }.each do |commit, group|
      places = repo.lead_back(commit, group.flat_map { |e| e["places"] }) if commits.include?(commit)
      next result[:no_map] += group.size unless places

      group.each do |e|
        place = places.shift(e["places"].size).lazy.filter_map { |file, line| at(repo, commit, file, line) if file }.first
        result[place ? :located : :lost] << e.reject { |k, _| k == "places" }.merge(place || {})
      end
    end
    result.update(located: merge(result[:located], SAME), lost: merge(result[:lost], %w[error_class detail screen]))
  end

  def valid?(error, repo)
    error.is_a?(Hash) && error.keys.sort == FORMS.keys.sort &&
      FORMS.all? { |name, form| error[name].nil? ? OPTIONAL.include?(name) : fits?(form, error[name]) } && repo.in_history?(error["commit_sha"])
  end

  def fits?(form, value) = form.is_a?(Proc) ? form.call(value) : value.is_a?(String) && form.match?(value)

  # The line itself tells errors apart: its number moves when something else is edited, and names are shortened in the built files.
  def at(repo, commit, file, line)
    code = repo.line(commit, ROOT + file, line).to_s.strip
    { "app" => APP, "file" => file, "line" => line, "code" => code[0, MAX_CODE] } unless code.empty?
  end

  # Browsers stop at different columns, and each version has other files. The latest one says the rest.
  def merge(errors, same)
    errors.group_by { |e| e.values_at(*same) }.values.map do |group|
      group.max_by { |e| e["last_seen"] }.merge("count" => group.sum { |e| e["count"] }, "first_seen" => group.map { |e| e["first_seen"] }.min)
    end
  end

  # Node.js reads source maps by itself; Ruby does not.
  def lead_back(folder, places)
    out, err, status = Open3.capture3("node", File.join(__dir__, "screen_places.mjs"), folder, stdin_data: JSON.generate(places))
    abort "::error::source mapを読めなかった: #{err.lines.grep(/Error/).first.to_s.strip}" unless status.success?
    JSON.parse(out)
  end
end
