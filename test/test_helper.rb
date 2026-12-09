# frozen_string_literal: true

# Shared setup: coverage gate (COVERAGE=1), warnings gate (WARNINGS_GATE=1)
# and a minitest 4.3 -> 6.0 compatibility shim.

# EASY_HTTP_LIB points the tests at another copy of lib (used for mutation checks).
LIB_DIR = ENV['EASY_HTTP_LIB'] || File.expand_path('../lib', __dir__)
$LOAD_PATH.unshift(LIB_DIR) unless $LOAD_PATH.include?(LIB_DIR)

if ENV['COVERAGE'] == '1'
  require 'simplecov'
  SimpleCov.start do
    enable_coverage :branch
    track_files 'lib/**/*.rb'
    add_filter '/test/'
    minimum_coverage line: 100, branch: 100
  end
end

if ENV['WARNINGS_GATE'] == '1'
  unless defined?(Warning) && Warning.respond_to?(:warn)
    abort 'WARNINGS_GATE=1 needs a Ruby with Warning.warn (2.4 or later); the gate cannot run here'
  end

  # Records warnings that point into lib/. Installed before lib is loaded.
  module LibWarningRecorder
    @offenders = []

    PROBE = 'easy_http_maker warnings gate recorder probe'

    @probes = 0

    class << self
      attr_reader :offenders
      attr_accessor :probes

      # True while Warning.warn still reaches the recorder (CC-23): a test that
      # replaced Warning.warn without chaining to it would have removed it.
      def installed?
        before = @probes
        Warning.warn("#{PROBE}\n")
        @probes == before + 1
      end
    end

    # Forwards without an empty keyword Hash: Ruby 2.4 to 2.6 would pass it on as an extra argument.
    def warn(message, **options)
      if message.include?(PROBE)
        LibWarningRecorder.probes += 1
        return nil
      end
      unless message.include?('DEPRECATION:') || !message.include?(LIB_DIR)
        LibWarningRecorder.offenders << message
      end
      options.empty? ? super(message) : super(message, **options)
    end
  end
  Warning.extend(LibWarningRecorder)
end

require 'minitest/autorun'

# minitest 4.x (Ruby 2.0, 2.1) has no Minitest::Test.
unless defined?(Minitest::Test)
  module Minitest
    Test = ::MiniTest::Unit::TestCase
  end
end

if ENV['WARNINGS_GATE'] == '1'
  Minitest.after_run do
    unless LibWarningRecorder.installed?
      $stderr.puts 'warnings gate failed: the Warning.warn recorder is no longer installed'
      exit 1
    end
    unless LibWarningRecorder.offenders.empty?
      $stderr.puts "warnings gate failed:\n#{LibWarningRecorder.offenders.join}"
      exit 1
    end
  end
end

require 'stringio'
require 'timeout'
require 'easy_http'
require_relative 'support/test_server'
require_relative 'support/tls'
require_relative 'support/connect_proxy'

module TestHelpers
  def capture_stream(name)
    original = name == :stdout ? $stdout : $stderr
    captured = StringIO.new
    name == :stdout ? $stdout = captured : $stderr = captured
    yield
    captured.string
  ensure
    name == :stdout ? $stdout = original : $stderr = original
  end

  def capture_stderr(&block)
    capture_stream(:stderr, &block)
  end

  def capture_stdout(&block)
    capture_stream(:stdout, &block)
  end

  # Starts a server that is stopped when the test ends.
  def start_server(options = {}, &handler)
    server = TestServer.new(options, &handler)
    servers << server
    server.start
  end

  def servers
    @servers ||= []
  end

  def last_request(server)
    server.requests.last
  end

  # Runs the block with Ruby's deprecation warnings on or off, whichever the
  # running Ruby uses to decide (Warning[:deprecated] or $VERBOSE).
  def with_deprecation_warnings(enabled)
    verbose = $VERBOSE
    can_set = defined?(Warning) && Warning.respond_to?(:[]=)
    deprecated = Warning[:deprecated] if can_set
    $VERBOSE = enabled
    Warning[:deprecated] = enabled if can_set
    yield
  ensure
    $VERBOSE = verbose
    Warning[:deprecated] = deprecated if can_set
  end

  # Bounded waits: a thread that never arrives fails its test instead of hanging the run.
  def pop_bounded(queue, seconds = 10)
    Timeout.timeout(seconds) { queue.pop }
  end

  def join_bounded(threads, seconds = 10)
    Array(threads).each { |thread| flunk 'a thread did not finish in time' unless thread.join(seconds) }
  end

  # Waits for a forked child; a child that hangs fails the test instead of the run.
  def wait_for_child(pid, seconds = 30)
    limit = Time.now + seconds
    loop do
      done, status = Process.waitpid2(pid, Process::WNOHANG)
      return status if done
      if Time.now > limit
        Process.kill('KILL', pid)
        Process.wait(pid)
        flunk 'the forked child did not finish'
      end
      sleep 0.02
    end
  end

  # Runs the block inside a Signal.trap handler (where Ruby forbids locking a Mutex)
  # and returns its value, or the exception it raised. The wait is bounded.
  def run_in_trap(signal, seconds = 15)
    result = nil
    finished = false
    previous = Signal.trap(signal) do
      result = begin
        yield
      rescue Exception => e
        e
      end
      finished = true
    end
    Process.kill(signal, Process.pid)
    limit = Time.now + seconds
    sleep 0.02 until finished || Time.now > limit
    flunk 'the trap handler did not finish' unless finished
    result
  ensure
    Signal.trap(signal, previous || 'DEFAULT')
  end

  def with_env(name, value)
    previous = ENV[name]
    ENV[name] = value
    yield
  ensure
    ENV[name] = previous
  end
end

# Records what reaches Warning.warn while a test asks for it, then passes it on.
module WarningProbe
  @reaches = nil

  class << self
    attr_accessor :messages, :hook

    # Installs the probe once; Ruby has no way to remove a Warning extension.
    def install
      Warning.extend(self) unless Warning.singleton_class.include?(self)
    end

    # Capability probe: does Kernel#warn call Warning.warn on this Ruby? Ruby 2.4
    # has Warning.warn but Kernel#warn only uses it from Ruby 2.5 on.
    def kernel_warn_reaches_hooks?
      return @reaches unless @reaches.nil?
      @reaches = probe
    end

    private

    def probe
      return false unless defined?(Warning) && Warning.respond_to?(:warn)
      install
      self.messages = []
      saved = $stderr
      $stderr = StringIO.new
      begin
        Kernel.warn('easy_http_maker capability probe')
      ensure
        $stderr = saved
      end
      !messages.empty?
    ensure
      self.messages = nil
    end
  end

  def warn(message, **options)
    WarningProbe.messages << message if WarningProbe.messages
    hook = WarningProbe.hook
    WarningProbe.hook = nil
    hook.call(message) if hook
    options.empty? ? super(message) : super(message, **options)
  end
end

# Base class of every test: shared helpers and server cleanup.
class EasyHttpTest < Minitest::Test
  include TestHelpers

  def teardown
    servers.each(&:stop)
  end
end

OK_REPLY = [200, { 'Content-Type' => 'text/plain' }, 'ok'].freeze
