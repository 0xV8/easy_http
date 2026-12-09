# frozen_string_literal: true

require 'rbconfig'
require 'tmpdir'
require_relative 'test_helper'

# CC-23: the gate fails a run in which a test replaced Warning.warn without
# chaining to the recorder. Proven by running tiny test files in subprocesses.
class WarningsGateTest < EasyHttpTest
  HELPER = File.expand_path('test_helper.rb', __dir__)

  def run_gate(body)
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'probe_test.rb')
      File.open(file, 'w') do |io|
        io.puts "require #{HELPER.inspect}"
        io.puts 'class ProbeTest < EasyHttpTest'
        io.puts "  def test_probe\n#{body}\n    assert true\n  end"
        io.puts 'end'
      end
      output = IO.popen({ 'WARNINGS_GATE' => '1', 'COVERAGE' => nil },
                        [RbConfig.ruby, '-I', LIB_DIR, '-I', __dir__, file, err: [:child, :out]], &:read)
      [$?.success?, output]
    end
  end

  def gate_exists?
    defined?(Warning) && Warning.respond_to?(:warn)
  end

  def test_CC_23_a_test_that_replaces_warning_warn_fails_the_run
    skip 'Warning.warn is missing, so there is no gate here' unless gate_exists?
    ok, output = run_gate("    def Warning.warn(*) end")
    refute ok, output
    assert_match(/recorder is no longer installed/, output)
  end

  def test_CC_23_a_test_that_chains_to_the_recorder_passes
    skip 'Warning.warn is missing, so there is no gate here' unless gate_exists?
    body = "    Warning.extend(Module.new { def warn(message, **o); o.empty? ? super(message) : super(message, **o); end })"
    ok, output = run_gate(body)
    assert ok, output
  end

  def test_CC_23_an_untouched_run_passes
    skip 'Warning.warn is missing, so there is no gate here' unless gate_exists?
    ok, output = run_gate('')
    assert ok, output
  end
end
