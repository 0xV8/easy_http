# frozen_string_literal: true

require_relative 'test_helper'

class DeprecationTest < EasyHttpTest
  EXPECTED = '[easy_http_maker] DEPRECATION: EASY_HTTP is deprecated; use EasyHttpMaker::Client (see README). ' \
             'It will be removed in 2.0.'

  def setup
    EasyHttpMaker::Deprecation.reset!
  end

  def teardown
    super
    EasyHttpMaker::Deprecation.reset!
  end

  def test_EH_81_message_is_exact_and_written_once
    output = capture_stderr do
      3.times { EasyHttpMaker::Deprecation.warn_once }
    end
    assert_equal "#{EXPECTED}\n", output
  end

  def test_EH_81_reset_allows_another_notice
    first = capture_stderr { EasyHttpMaker::Deprecation.warn_once }
    EasyHttpMaker::Deprecation.reset!
    second = capture_stderr { EasyHttpMaker::Deprecation.warn_once }
    assert_equal first, second
    refute_empty second
  end

  def test_EH_81_is_thread_safe
    output = capture_stderr do
      Array.new(12) { Thread.new { EasyHttpMaker::Deprecation.warn_once } }.each(&:join)
    end
    assert_equal 1, output.lines.count
  end
end
