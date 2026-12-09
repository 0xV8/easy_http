# frozen_string_literal: true

require 'rbconfig'
require 'rake/testtask'

RUBY = RbConfig.ruby

Rake::TestTask.new(:test) do |task|
  task.libs << 'lib' << 'test'
  task.test_files = ['test/all.rb']
end

desc 'Run the suite with the 100% line and branch coverage gate'
task :coverage do
  sh({ 'COVERAGE' => '1' }, RUBY, '-Ilib', '-Itest', 'test/all.rb')
end

desc 'Build the gem, install it into an empty GEM_HOME and exercise it'
task :package_smoke do
  require 'tmpdir'
  Dir.mktmpdir('easy_http_maker_smoke') do |home|
    sh 'gem', 'build', 'easy_http_maker.gemspec', '--output', File.join(home, 'easy_http_maker.gem')
    gem_home = File.join(home, 'gems')
    sh 'gem', 'install', '--local', '--no-document', '--install-dir', gem_home, File.join(home, 'easy_http_maker.gem')
    # Bundler variables are cleared so the script sees only the installed gem.
    clean = { 'GEM_HOME' => gem_home, 'GEM_PATH' => gem_home, 'RUBYOPT' => nil, 'RUBYLIB' => nil,
              'BUNDLE_GEMFILE' => nil, 'BUNDLE_BIN_PATH' => nil }
    sh(clean, RUBY, File.expand_path('test/package_smoke.rb', __dir__),
       chdir: home)
  end
end

desc 'Opt-in checks against the public internet (EASY_HTTP_MAKER_LIVE=1)'
task :live do
  abort 'set EASY_HTTP_MAKER_LIVE=1 to run the live checks' unless ENV['EASY_HTTP_MAKER_LIVE'] == '1'
  sh RUBY, '-Ilib', '-Itest', '-e', 'Dir["test/live/*_test.rb"].sort.each { |file| require File.expand_path(file) }'
end

task default: :test
