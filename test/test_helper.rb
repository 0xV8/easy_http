# frozen_string_literal: true

# Shared setup: coverage gate (COVERAGE=1), warnings gate (WARNINGS_GATE=1)
# and a minitest 4.3 -> 6.0 compatibility shim.

LIB_DIR = File.expand_path('../lib', __dir__)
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
  # Records warnings that point into lib/. Installed before lib is loaded.
  module LibWarningRecorder
    @offenders = []

    class << self
      attr_reader :offenders
    end

    def warn(message, *rest, **options)
      unless message.include?('DEPRECATION:') || !message.include?(LIB_DIR)
        LibWarningRecorder.offenders << message
      end
      super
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
    unless LibWarningRecorder.offenders.empty?
      $stderr.puts "warnings gate failed:\n#{LibWarningRecorder.offenders.join}"
      exit 1
    end
  end
end

require 'stringio'
require 'easy_http'
require_relative 'support/test_server'
require_relative 'support/tls'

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

  def with_env(name, value)
    previous = ENV[name]
    ENV[name] = value
    yield
  ensure
    ENV[name] = previous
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
