# frozen_string_literal: true

# Exercises the installed gem (not the working tree): run it from a directory
# outside the repository with GEM_HOME and GEM_PATH pointing at the directory
# the built gem was installed into.
require 'rubygems'
require_relative 'support/test_server'

def check(condition, message)
  return if condition
  warn "package smoke failed: #{message}"
  exit 1
end

gem_home = ENV['GEM_HOME'].to_s
check(!gem_home.empty?, 'GEM_HOME must point at the install directory')
check(Dir.pwd != File.expand_path('..', __dir__), 'run from outside the repository')

require 'easy_http_maker'
spec = Gem.loaded_specs['easy_http_maker']
check(spec, 'easy_http_maker was not loaded through rubygems')
check(spec.full_gem_path.start_with?(File.realpath(gem_home)), "gem loaded from #{spec.full_gem_path}")
check(EasyHttpMaker::VERSION == spec.version.to_s, 'VERSION mismatch')
check(!defined?(EASY_HTTP), 'easy_http_maker must not define EASY_HTTP')

server = TestServer.new { |_request| [200, { 'Content-Type' => 'application/json' }, '{"smoke":true}'] }.start
begin
  response = EasyHttpMaker::Client.new.get(server.url('/smoke'), query: { a: 1 })
  check(response.status == 200 && response.json == { 'smoke' => true }, 'Client#get failed')
  check(server.requests.last.target == '/smoke?a=1', 'query was not sent')

  require 'easy_http'
  check(defined?(EASY_HTTP), 'easy_http did not define EASY_HTTP')
  result = EASY_HTTP.get(server.url('/legacy'))
  check(result == { 'smoke' => true }, "EASY_HTTP.get returned #{result.inspect}")
ensure
  server.stop
end

loaded = $LOADED_FEATURES.grep(/easy_http/).reject { |path| path.start_with?(File.realpath(gem_home)) }
check(loaded.reject { |path| path.include?('/test/') }.empty?, "loaded from outside the gem: #{loaded.inspect}")
puts 'package smoke ok'
