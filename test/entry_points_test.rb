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
    names = %w[budget client deprecation errors headers json_body legacy legacy_session legacy_statuses policy pool response
               target transport version]
    expected = names.map { |name| "lib/easy_http_maker/#{name}.rb" }
    expected += %w[lib/easy_http.rb lib/easy_http_maker.rb]
    expected += %w[request/connection_adapter request/request_params response/response
                   response/exception].map { |name| "lib/easy_http/#{name}.rb" }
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

  LEGACY_NAMES = %w[Easy_http_Request Send_request Easy_http_Response Easy_http_Execption].freeze

  def test_EH_89_the_gem_entry_does_not_define_the_old_names
    assert ruby_with_lib("require 'easy_http_maker'; exit(#{LEGACY_NAMES.inspect}.any? { |n| Object.const_defined?(n) } ? 1 : 0)")
  end

  def test_EH_89_the_compat_entry_restores_the_old_names
    assert ruby_with_lib("require 'easy_http'; exit(#{LEGACY_NAMES.inspect}.all? { |n| Object.const_defined?(n) } ? 0 : 1)")
  end

  def test_EH_89_the_old_require_paths_load_the_compat_entry
    %w[request/connection_adapter request/request_params response/response response/exception].each do |path|
      assert ruby_with_lib("require 'easy_http/#{path}'; exit(defined?(EASY_HTTP) && defined?(Send_request::Connection_Adapter) ? 0 : 1)"), path
    end
  end

  def test_CC_63_the_feature_table_is_private
    assert ruby_with_lib("require 'easy_http'; exit(EasyHttpMaker.constants.include?(:CGI_FEATURES) ? 1 : 0)")
  end

  # Runs +code+ with every warning on that this Ruby has; returns [status ok?, stderr].
  def ruby_with_warnings(code)
    flags = ['-w']
    flags << '-W:deprecated' if system(RbConfig.ruby, '-W:deprecated', '-e', '1', out: File::NULL, err: File::NULL)
    stderr = IO.popen([RbConfig.ruby, *flags, '-I', LIB_DIR, '-e', code, err: [:child, :out]], &:read)
    [$?.success?, stderr]
  end

  def test_CC_63_loading_the_compat_entry_prints_no_warning
    ok, output = ruby_with_warnings("require 'easy_http'; exit(defined?(CGI) && CGI.respond_to?(:escape) ? 0 : 1)")
    assert ok, output
    assert_equal '', output
  end

  def test_CC_63_the_compat_entry_loads_cgi_and_the_gem_entry_does_not
    assert ruby_with_lib("require 'easy_http'; exit(defined?(CGI) && CGI.respond_to?(:escape) ? 0 : 1)")
    assert ruby_with_lib("require 'easy_http_maker'; exit($LOADED_FEATURES.any? { |f| f =~ /cgi/ } ? 1 : 0)")
  end

  def test_EH_A15_readme_describes_the_real_package
    readme = File.open(File.join(ROOT, 'README.md'), 'r:UTF-8', &:read)
    assert_includes readme, 'gem install easy_http_maker'
    assert_includes readme, "require 'easy_http_maker'"
    assert_match(/Ruby 2\.0 to 4\.0/, readme)
    refute_includes readme.downcase, 'sending notifications'
  end

  def test_EH_3_internal_helpers_are_private_constants
    %i[Headers Target Budget Transport DeadlineExpired Pool Policy LegacyPolicy LegacySession].each do |name|
      refute EasyHttpMaker.constants.include?(name), name.to_s
    end
  end
end
