# 2026-12-24: Terraform's prevent_destroy does not help when the whole block is removed, and would also stop
# "terraform destroy". infra/plan.sh stops such a plan before anyone is asked to approve it.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"

class InfraPlanTest < Minitest::Test
  SCRIPT = File.expand_path("../../../infra/plan.sh", __dir__)
  DATABASE = "cloudflare_d1_database.error_receiver".freeze

  def plan(changes, *options)
    Dir.mktmpdir do |dir|
      shown = JSON.dump(resource_changes: changes.map { |address, actions| { address: address, change: { actions: actions } } })
      File.write("#{dir}/shown", shown)
      File.write("#{dir}/terraform", <<~SH, perm: 0o755)
        #!/usr/bin/env bash
        if [ "$1" = show ]; then cat "#{dir}/shown"; else echo "https://error-receiver.taro.workers.dev"; fi
      SH
      output, log, status = Open3.capture3({ "PATH" => "#{dir}:#{ENV["PATH"]}" }, "bash", SCRIPT, "#{dir}/plan", *options)
      [status.success?, output.lines(chomp: true), log]
    end
  end

  def test_a_plan_that_deletes_the_database_fails
    [%w[delete], %w[delete create], %w[create delete]].each do |actions|
      ok, lines, = plan({ DATABASE => actions }, "-lock=false")
      refute ok, actions
      assert_empty lines
    end
  end

  def test_destroying_may_delete_the_database
    assert_equal [true, ["delete #{DATABASE}"]], plan({ DATABASE => %w[delete] }, "-lock=false", "-destroy").first(2)
  end

  def test_other_changes_are_listed
    ok, lines, log = plan({ DATABASE => %w[no-op], "cloudflare_worker_version.error_receiver" => %w[create delete] })
    assert ok
    assert_equal ["create+delete cloudflare_worker_version.error_receiver"], lines
    refute_includes log, "taro"
  end

  def test_nothing_to_change
    assert_equal [true, [""]], plan({ DATABASE => %w[no-op] }).first(2)
  end
end
