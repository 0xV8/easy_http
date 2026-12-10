# frozen_string_literal: true

require 'timeout'
require_relative 'test_helper'

class DeprecationTest < EasyHttpTest
  EXPECTED = '[easy_http_maker] DEPRECATION: EASY_HTTP is deprecated; use EasyHttpMaker::Client (see README). ' \
             'It will be removed in 2.0.'
  Deprecation = EasyHttpMaker::Deprecation

  def setup
    Deprecation.reset!
  end

  def teardown
    super
    Deprecation.reset!
  end

  def test_EH_81_message_is_exact_and_written_once
    output = capture_stderr do
      with_deprecation_warnings(true) { 3.times { Deprecation.warn_once } }
    end
    assert_equal "#{EXPECTED}\n", output
  end

  def test_EH_81_nothing_is_written_while_deprecation_warnings_are_off
    output = capture_stderr do
      with_deprecation_warnings(false) { 3.times { Deprecation.warn_once } }
    end
    assert_equal '', output
  end

  def test_EH_81_the_notice_appears_once_warnings_are_turned_on_later
    off = capture_stderr { with_deprecation_warnings(false) { Deprecation.warn_once } }
    on = capture_stderr { with_deprecation_warnings(true) { Deprecation.warn_once } }
    assert_equal '', off
    assert_equal "#{EXPECTED}\n", on
  end

  def test_EH_81_reset_allows_another_notice
    first = capture_stderr { with_deprecation_warnings(true) { Deprecation.warn_once } }
    Deprecation.reset!
    second = capture_stderr { with_deprecation_warnings(true) { Deprecation.warn_once } }
    assert_equal first, second
    refute_empty second
  end

  def test_EH_81_is_thread_safe
    output = capture_stderr do
      with_deprecation_warnings(true) do
        Array.new(12) { Thread.new { Deprecation.warn_once } }.each(&:join)
      end
    end
    assert_equal 1, output.lines.count
  end

  def test_EH_81_notices_always_print_once_each_with_a_fixed_prefix
    output = capture_stderr do
      with_deprecation_warnings(false) do
        2.times { Deprecation.notice(:scheme) }
        Deprecation.notice(:userinfo)
      end
    end
    lines = output.lines
    assert_equal 2, lines.length
    lines.each { |line| assert_match(/\A\[easy_http_maker\] NOTICE: /, line) }
    assert_match(/http:\/\//, lines.first)
    assert_match(/Authorization/, lines.last)
  end

  def test_EH_81_everything_goes_through_kernel_warn_so_verbose_nil_silences_it
    output = capture_stderr do
      previous = $VERBOSE
      begin
        $VERBOSE = nil
        Deprecation.notice(:scheme)
        Deprecation.warn_once
      ensure
        $VERBOSE = previous
      end
    end
    assert_equal '', output
  end

  # Only where Kernel#warn reaches Warning.warn (Ruby 2.5 and later).
  def test_EH_81_warning_hooks_receive_the_notices
    skip 'Kernel#warn does not call Warning.warn here' unless WarningProbe.kernel_warn_reaches_hooks?
    WarningProbe.messages = []
    capture_stderr { Deprecation.notice(:scheme) }
    assert(WarningProbe.messages.any? { |message| message.include?('NOTICE') })
  ensure
    WarningProbe.messages = nil
  end

  # A hook that calls the gem again must not deadlock on the notice helper.
  def test_EH_81_a_warning_hook_may_call_the_gem
    skip 'Kernel#warn does not call Warning.warn here' unless WarningProbe.kernel_warn_reaches_hooks?
    server = start_server { |_request| [200, {}, '{"ok":true}'] }
    seen = []
    WarningProbe.hook = lambda do |message|
      seen << message
      EASY_HTTP.get(server.url, headers: 7)
    end
    result = nil
    Timeout.timeout(10) { capture_stderr { result = Deprecation.notice(:scheme) } }
    assert_nil result
    assert_equal 1, seen.length
    assert_equal 1, server.requests.length
  ensure
    WarningProbe.hook = nil
  end
end
