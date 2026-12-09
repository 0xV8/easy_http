# frozen_string_literal: true

# The version is read with a regex instead of requiring lib, so coverage tools
# see lib/easy_http_maker/version.rb executed by the test run.
version = File.read(File.expand_path('lib/easy_http_maker/version.rb', __dir__))[/VERSION = '([^']+)'/, 1]

Gem::Specification.new do |gem_spec|
  gem_spec.name = 'easy_http_maker'
  gem_spec.version = version
  gem_spec.authors = ['Vipin Kumar', 'Kushagra Sharma']
  gem_spec.email = ['vpnkumar.kumar1@gmail.com']
  gem_spec.summary = 'Small, safe HTTP client with timeouts, size limits and redirect protection.'
  gem_spec.description = 'Simple HTTP client for Ruby 2.0 to 4.0 with verified TLS, request and total timeouts, ' \
                         'response size limits, safe redirects and a deprecated EASY_HTTP facade for 0.0.1 users. ' \
                         'No runtime dependencies.'
  gem_spec.homepage = 'https://github.com/0xV8/easy_http'
  gem_spec.license = 'MIT'
  gem_spec.required_ruby_version = '>= 2.0'
  gem_spec.metadata = {
    'source_code_uri' => 'https://github.com/0xV8/easy_http',
    'changelog_uri' => 'https://github.com/0xV8/easy_http/blob/master/docs/releases/CHANGELOG.md',
    'bug_tracker_uri' => 'https://github.com/0xV8/easy_http/issues',
    'rubygems_mfa_required' => 'true'
  }
  gem_spec.files = Dir['lib/**/*.rb'] + %w[README.md LICENSE]
  gem_spec.require_paths = ['lib']
end
