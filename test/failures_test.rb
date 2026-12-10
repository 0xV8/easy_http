# frozen_string_literal: true

require 'zlib'
require_relative 'test_helper'

class FailuresTest < EasyHttpTest
  def client
    @client ||= EasyHttpMaker::Client.new
  end

  def closed_port
    socket = TCPServer.new('127.0.0.1', 0)
    port = socket.addr[1]
    socket.close
    port
  end

  def test_EH_44_connection_refused
    port = closed_port
    error = assert_raises(EasyHttpMaker::ConnectionError) do
      client.get("http://127.0.0.1:#{port}/path?token=secret", headers: { 'Authorization' => 'Bearer hunter2' })
    end
    assert_kind_of SystemCallError, error.original
    assert_includes error.message, "GET http://127.0.0.1:#{port}/path failed"
    refute_includes error.message, 'secret'
    refute_includes error.message, 'hunter2'
  end

  def test_EH_44_unresolvable_host
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get('http://easy-http-maker.invalid/') }
    assert_kind_of SocketError, error.original
  end

  def test_EH_44_connection_closed_without_a_response
    server = start_server { |_request| ->(socket) { socket.close } }
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    assert_kind_of IOError, error.original
  end

  def test_EH_44_connection_closed_in_the_middle_of_the_body
    server = start_server do |_request|
      ->(socket) { socket.write("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nshort") }
    end
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    assert_kind_of EOFError, error.original
  end

  def test_EH_44_malformed_status_line
    server = start_server { |_request| ->(socket) { socket.write("garbage\r\n\r\n") } }
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    assert_kind_of Net::HTTPBadResponse, error.original
  end

  def test_EH_44_corrupt_compressed_body
    server = start_server { |_request| [200, { 'Content-Encoding' => 'gzip' }, 'this is not gzip data'] }
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    assert_kind_of Zlib::Error, error.original
  end

  def test_EH_44_compressed_body_is_decoded
    io = StringIO.new
    writer = Zlib::GzipWriter.new(io)
    writer.write('squeezed')
    writer.close
    server = start_server { |_request| [200, { 'Content-Encoding' => 'gzip' }, io.string] }
    assert_equal 'squeezed', client.get(server.url).body
  end

  def test_EH_44_timeout_message_hides_query_and_headers
    server = start_server { |_request| ->(_socket) { sleep 2 } }
    error = assert_raises(EasyHttpMaker::TimeoutError) do
      EasyHttpMaker::Client.new(read_timeout: 0.2).get(server.url('/p?key=abc'), headers: { 'X-Secret' => 'shh' })
    end
    refute_includes error.message, 'abc'
    refute_includes error.message, 'shh'
    assert_includes error.message, "GET #{server.url('/p')} failed"
  end

  def test_EH_44_malformed_content_length_is_wrapped
    server = start_server { |_request| ->(socket) { socket.write("HTTP/1.1 200 OK\r\nContent-Length: abc\r\n\r\nxx") } }
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    assert_kind_of Net::HTTPHeaderSyntaxError, error.original
  end

  def test_EH_44_malformed_content_range_on_partial_content_is_wrapped
    server = start_server do |_request|
      ->(socket) { socket.write("HTTP/1.1 206 Partial Content\r\nContent-Range: nonsense\r\n\r\nxx") }
    end
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    assert_kind_of Net::HTTPHeaderSyntaxError, error.original
  end

  def assert_no_leak(error, secret)
    assert_nil error.cause if error.respond_to?(:cause)
    assert_includes error.message, 'invalid'
    refute_includes error.message, secret
    refute_includes error.full_message, secret if error.respond_to?(:full_message)
  end

  def test_EH_44_url_parse_errors_leak_no_query_through_cause
    error = assert_raises(EasyHttpMaker::InvalidURLError) { client.get('http://exa mple.com/p?token=s3cret') }
    assert_no_leak(error, 's3cret')
    assert_kind_of URI::InvalidURIError, error.original
  end

  def test_EH_44_redirect_location_errors_leak_no_query_through_cause
    server = start_server { |_request| [302, { 'Location' => 'http://exa mple.com/p?token=s3cret' }, ''] }
    error = assert_raises(EasyHttpMaker::RedirectError) { client.get(server.url) }
    assert_no_leak(error, 's3cret')
  end

  def test_EH_44_wrapped_network_errors_have_no_cause
    port = closed_port
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get("http://127.0.0.1:#{port}/p?token=s3cret") }
    assert_nil error.cause if error.respond_to?(:cause)
    refute_includes error.message, 's3cret'
    refute_includes error.full_message, 's3cret' if error.respond_to?(:full_message)
  end

  def test_EH_72_message_is_method_url_class_and_the_original_message
    port = closed_port
    error = assert_raises(EasyHttpMaker::ConnectionError) { client.get("http://127.0.0.1:#{port}/p?q=1") }
    prefix = "GET http://127.0.0.1:#{port}/p failed: #{error.original.class}"
    assert error.message.start_with?(prefix), error.message
    assert_match(/\A#{Regexp.escape(prefix)}: \S/, error.message)
    assert_includes error.message, error.original.message
  end

  def test_EH_72_a_message_that_begins_with_the_class_name_is_not_repeated
    server = start_server { |_request| ->(_socket) { sleep 2 } }
    error = assert_raises(EasyHttpMaker::TimeoutError) { EasyHttpMaker::Client.new(read_timeout: 0.2).get(server.url('/p')) }
    assert_equal "GET #{server.url('/p')} failed: #{error.original.class}", error.message
  end

  # Ruby skips environment proxies for loopback targets, so the https target is
  # an unresolvable host; the proxy refuses the CONNECT.
  def with_proxy_env(proxy)
    names = %w[https_proxy HTTPS_PROXY http_proxy HTTP_PROXY no_proxy NO_PROXY]
    saved = names.map { |name| [name, ENV[name]] }
    names.each { |name| ENV[name] = nil }
    ENV['http_proxy'] = proxy.url # Net::HTTP reads http_proxy for https targets too
    ENV['no_proxy'] = ''
    yield
  ensure
    saved.each { |name, value| ENV[name] = value }
  end

  def test_EH_44_a_proxy_refusing_connect_is_a_connection_error
    [407, 502].each do |status|
      proxy = ConnectProxy.new(status).start
      begin
        error = with_proxy_env(proxy) do
          assert_raises(EasyHttpMaker::ConnectionError, status.to_s) { client.get('https://example.invalid/p?q=secret') }
        end
        # Net::HTTP.new reads the proxy from the environment on every supported Ruby.
        assert_kind_of Net::ProtocolError, error.original
        assert_match(/\ACONNECT example\.invalid:443/, proxy.recorded.first)
        refute_includes error.message, 'secret'
      ensure
        proxy.stop
      end
    end
  end

  def test_EH_87_the_facade_re_raises_the_proxy_error_unchanged
    proxy = ConnectProxy.new(407).start
    # The facade's proxy is whatever Net::HTTP.start passes (what changed in Ruby 2.5 is `start`: :ENV from
    # 2.5, nil before), unlike Net::HTTP.new, which has always read the environment.
    probe = Class.new(Net::HTTP) do
      def self.new(_host, _port = nil, proxy = nil, *_rest)
        throw :probe, proxy
      end
    end
    expected = catch(:probe) { probe.start('x.invalid') } == :ENV ? Net::ProtocolError : SocketError
    with_proxy_env(proxy) do
      assert_raises(expected) { capture_stderr { EASY_HTTP.get('https://example.invalid/') } }
    end
  ensure
    proxy.stop
  end
end
