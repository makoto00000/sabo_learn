# Lists the E2E tests, so Claude can name the one that covers a screen check but cannot invent one.
# Prints the JSON schema for Claude with the titles filled in.
require "json"

module E2eCatalog
  DIR = "frontend/app/e2e".freeze
  CI_NAME = "E2E Test".freeze
  NONE = "なし".freeze

  module_function

  def titles(dir = File.expand_path("../../#{DIR}", __dir__))
    Dir[File.join(dir, "*.spec.ts")].sort.flat_map { |f| File.read(f).scan(/^test\(\s*(["'`])(.+?)\1/).map(&:last) }
  end

  def schema(base, titles)
    bad = titles.grep(/['\r\n]/)
    raise ArgumentError, "a title cannot be passed to Claude: #{bad.first}" unless bad.empty?

    checks = base.dig("properties", "screen_checks", "items")
    checks["properties"]["e2e"]["enum"] = titles + [NONE]
    base
  end
end

if $PROGRAM_NAME == __FILE__
  base = JSON.parse(File.read(File.join(__dir__, "dependabot_pr_comment.schema.json")))
  puts JSON.generate(E2eCatalog.schema(base, E2eCatalog.titles))
end
