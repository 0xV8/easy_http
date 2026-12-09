# frozen_string_literal: true

require 'rbconfig'
require 'rubygems'
require_relative 'test_helper'

class EntryPointsTest < EasyHttpTest
  ROOT = File.expand_path('..', __dir__)

  def ruby_with_lib(code)
    system(RbConfig.ruby, '-I', LIB_DIR, '-e', code, out: File::NULL, err: File::NULL)
  end

  def test_EH_4_version
    assert_equal '1.0.0', EasyHttpMaker::VERSION
  end

  def test_EH_1_gem_entry_does_not_define_legacy_constant
    assert ruby_with_lib("require 'easy_http_maker'; exit(defined?(EASY_HTTP) ? 1 : 0)")
  end

  def test_EH_2_compat_entry_loads_gem_and_facade
    assert ruby_with_lib("require 'easy_http'; exit(defined?(EASY_HTTP) && defined?(EasyHttpMaker::Client) ? 0 : 1)")
  end

  def test_EH_3_file_layout
    expected = %w[budget client deprecation errors headers legacy response target transport version].map { |name| "lib/easy_http_maker/#{name}.rb" }
    expected += %w[lib/easy_http.rb lib/easy_http_maker.rb]
    actual = Dir.chdir(ROOT) { Dir['lib/**/*.rb'].sort }
    assert_equal expected.sort, actual
  end

  def test_EH_A1_every_packaged_file_loads_on_its_own
    spec = Gem::Specification.load(File.join(ROOT, 'easy_http_maker.gemspec'))
    packaged = spec.files.select { |file| file.end_with?('.rb') }.sort
    assert_equal Dir.chdir(ROOT) { Dir['lib/**/*.rb'].sort }, packaged
    packaged.each do |file|
      feature = file.sub(%r{\Alib/}, '').sub(/\.rb\z/, '')
      assert ruby_with_lib("require #{feature.inspect}"), "#{feature} must load by itself"
    end
  end

  def test_EH_A8_gem_name_and_homepage
    spec = Gem::Specification.load(File.join(ROOT, 'easy_http_maker.gemspec'))
    assert_equal 'easy_http_maker', spec.name
    assert_equal 'https://github.com/0xV8/easy_http', spec.homepage
    assert_equal '1.0.0', spec.version.to_s
    assert_empty spec.runtime_dependencies
    assert_equal 'true', spec.metadata['rubygems_mfa_required']
    assert_equal 'https://github.com/0xV8/easy_http/blob/master/docs/releases/CHANGELOG.md',
                 spec.metadata['changelog_uri']
  end

  def test_EH_A14_no_unnamespaced_legacy_constants
    %w[Easy_http_Request Send_request Easy_http_Response Easy_http_Execption].each do |name|
      refute Object.const_defined?(name), name
    end
  end

  def test_EH_A15_readme_describes_the_real_package
    readme = File.read(File.join(ROOT, 'README.md'))
    assert_includes readme, 'gem install easy_http_maker'
    assert_includes readme, "require 'easy_http_maker'"
    assert_match(/Ruby 2\.0 to 4\.0/, readme)
    refute_includes readme.downcase, 'sending notifications'
  end

  def test_EH_3_internal_helpers_are_private_constants
    %i[Headers Target Budget Transport DeadlineExpired].each do |name|
      refute EasyHttpMaker.constants.include?(name), name.to_s
    end
  end
end
