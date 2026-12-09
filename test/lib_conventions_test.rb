# frozen_string_literal: true

require_relative 'test_helper'

# Static checks of the compatibility rules (CC-2, CC-3, CC-5, CC-21, EH-88).
class LibConventionsTest < EasyHttpTest
  # Read as UTF-8 whatever the default external encoding is (US-ASCII on old Rubies).
  def utf8_lines(file)
    File.open(file, 'r:UTF-8') { |io| io.readlines }
  end

  FILES = Dir[File.join(LIB_DIR, '**', '*.rb')].sort

  def code_lines
    FILES.flat_map do |file|
      utf8_lines(file).each_with_index.map { |line, index| [file, index + 1, line] }
    end.reject { |_, _, line| line.strip.start_with?('#') }
  end

  def assert_none(pattern, message)
    hits = code_lines.select { |_, _, line| line =~ pattern }
    assert_empty hits.map { |file, number, _| "#{File.basename(file)}:#{number}" }, message
  end

  def test_CC_2_banned_syntax_and_methods
    {
      /&\./ => 'safe navigation',
      /<<~/ => 'squiggly heredoc',
      /\.(to_h|compact|transform_keys|transform_values|slice|except|dig|filter_map|sum|match\?|unpack1)\b/ => 'new methods',
      /\.(delete_prefix|delete_suffix|scrub|then|yield_self|clamp|full_message|cause)\b/ => 'new methods',
      /\bProcess\.clock_gettime\b/ => 'clock_gettime',
      /\bprivate def\b/ => 'private def',
      /\bFixnum\b|\bBignum\b|File\.exists\?|URI\.(escape|encode)\b/ => 'removed apis',
      /\buplevel:|\bcategory:/ => 'warn keywords',
      /HTTPServerException|HTTPClientException/ => 'renamed net/http constants',
      /require ['"](base64|cgi|logger|ostruct|set)['"]/ => 'removed default gems',
      /\bSet\b/ => 'Set',
      /\{\s*'[^']*':/ => 'quoted symbol keys',
      /\+'/ => 'unary plus on strings'
    }.each { |pattern, name| assert_none(pattern, name) }
  end

  def test_CC_2_no_required_keyword_arguments
    assert_none(/def [^(\n]*\([^)]*\b[a-z_]+:\s*[,)]/, 'required keyword argument')
  end

  def test_CC_3_frozen_string_literal_header
    FILES.each do |file|
      assert_equal "# frozen_string_literal: true\n", utf8_lines(file).first, file
    end
  end

  def test_CC_5_no_version_conditionals
    assert_none(/RUBY_VERSION|RUBY_ENGINE|RUBY_PLATFORM|Gem::Version|RUBY_PATCHLEVEL/, 'version checks')
  end

  def test_CC_21_no_coverage_waivers
    assert_empty FILES.select { |file| utf8_lines(file).any? { |line| line.include?('nocov') } }
  end

  def test_EH_A7_EH_88_nothing_writes_to_stdout
    assert_none(/\$stdout|STDOUT|^\s*(puts|print|p|pp)\b/, 'stdout writes')
  end
end
