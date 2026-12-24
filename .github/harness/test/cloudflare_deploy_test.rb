# 2026-12-24: the token that can change Cloudflare is only for the job a person approves. A workflow is easy to edit
# in a way that hands it to another job, such as one where an AI runs, so this checks every workflow.
require "minitest/autorun"
require "yaml"

class CloudflareDeployTest < Minitest::Test
  DIR = File.expand_path("../../workflows", __dir__)
  FILE = "cloudflare_deploy.yml".freeze
  WRITE = "CLOUDFLARE_API_TOKEN".freeze
  READ = "CLOUDFLARE_READ_TOKEN".freeze

  # [workflow, job, content of the job] of every job that names the secret
  def users(secret)
    Dir["#{DIR}/*.yml"].flat_map do |path|
      YAML.load_file(path).fetch("jobs").map { |name, job| [File.basename(path), name, job] }
    end.select { |_, _, job| job.to_s.include?("secrets.#{secret}") }
  end

  def deploy = YAML.load_file("#{DIR}/#{FILE}")

  def test_only_the_approved_job_gets_what_can_change_cloudflare
    assert_equal [[FILE, "apply"]], users(WRITE).map { |f, j, _| [f, j] }
    assert_equal "cloudflare", deploy["jobs"]["apply"]["environment"]
  end

  def test_only_the_plan_gets_the_reading_token
    assert_equal [[FILE, "plan"]], users(READ).map { |f, j, _| [f, j] }
    assert_equal "cloudflare-plan", deploy["jobs"]["plan"]["environment"]
  end

  # Secrets outside jobs would reach all of them, and all secrets can be passed on without naming them.
  def test_no_workflow_passes_secrets_on_unnamed
    Dir["#{DIR}/*.yml"].each do |path|
      workflow = YAML.load_file(path)
      refute_includes workflow.reject { |k, _| k == "jobs" }.to_s, "secrets.", path
      refute_match(/secrets: *inherit|toJSON\(secrets\)|secrets\[/, File.read(path), path)
    end
  end

  # What is installed from npm must not see a token, except wrangler when Terraform changes the tables.
  def test_the_build_gets_no_token
    deploy["jobs"].each_value do |job|
      refute_includes job["env"].to_s, "secrets."
      build = job["steps"].select { |step| step["run"].to_s.include?("npm") }
      assert_equal 1, build.size
      refute_includes build.first.to_s, "secrets."
    end
  end

  # Code of a pull request must not run with these tokens.
  def test_it_runs_only_for_develop
    assert_equal %w[push workflow_dispatch], deploy[true].keys.sort
    assert_equal ["develop"], deploy[true]["push"]["branches"]
    assert_match(/refs\/heads\/develop/, deploy["jobs"]["plan"]["if"])
    assert_equal "plan", deploy["jobs"]["apply"]["needs"]
  end
end
