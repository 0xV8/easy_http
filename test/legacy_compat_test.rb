# frozen_string_literal: true

require 'zlib'
require 'stringio'
require_relative 'test_helper'

# CC-60/61: code written for 0.0.1 keeps running. Each test below corresponds
# to a row of docs/research/2026-12-09-compatibility-audit.md and uses the
# usage from 0.0.1's README (`require 'easy_http'` and EASY_HTTP.get/post/put/patch).
class LegacyCompatTest < EasyHttpTest
  def setup
    EasyHttpMaker::Deprecation.reset!
  end

  def teardown
    super
    EasyHttpMaker::Deprecation.reset!
  end

  def quietly
    result = nil
    capture_stderr { result = yield }
    result
  end

  def json_server(body = '{"ok":true}')
    start_server { |_request| [200, { 'Content-Type' => 'application/json' }, body] }
  end

  # README: EASY_HTTP.get(url, options = {}), patch, post, put.
  def test_README_usage_verbatim
    server = json_server
    url = server.url('/readme')
    options = {}
    results = quietly do
      [EASY_HTTP.get(url, options), EASY_HTTP.patch(url, options), EASY_HTTP.post(url, options),
       EASY_HTTP.put(url, options)]
    end
    assert_equal [{ 'ok' => true }] * 4, results
    assert_equal %w[GET PATCH POST PUT], server.requests.map(&:method)
  end

  def test_row_non_json_bodies_are_nil_and_json_scalars_are_parsed
    {
      '<p>hi</p>' => nil, '' => nil, '{broken' => nil, 'plain' => nil, '[1,2]' => [1, 2]
    }.each do |body, expected|
      server = start_server { |_request| [200, {}, body] }
      result = quietly { EASY_HTTP.get(server.url) }
      expected.nil? ? assert_nil(result, body) : assert_equal(expected, result, body)
    end
  end

  # Old json versions reject a bare scalar, as they did for 0.0.1 on that Ruby.
  def test_row_json_scalars_parse_as_the_running_jsons_parse_does
    ['42', 'null', '"s"', 'true'].each do |body|
      server = start_server { |_request| [200, {}, body] }
      expected = (JSON.parse(body, create_additions: false) rescue nil)
      actual = quietly { EASY_HTTP.get(server.url) }
      expected.nil? ? assert_nil(actual, body) : assert_equal(expected, actual, body)
    end
  end

  def test_row_json_is_parsed_without_creating_additions
    body = '{"json_class":"Range","a":[1,2,false]}'
    result = quietly { EASY_HTTP.get(json_server(body).url) }
    assert_equal({ 'json_class' => 'Range', 'a' => [1, 2, false] }, result)
  end

  def test_row_user_agent_is_ruby_and_there_is_no_size_limit
    server = start_server { |_request| [200, {}, '[' + ('1,' * (6 * 1024 * 1024)) + '1]'] }
    assert_equal 6 * 1024 * 1024 + 1, quietly { EASY_HTTP.get(server.url) }.length
    assert_equal 'Ruby', last_request(server).headers['user-agent']
  end

  def test_row_net_http_retries_an_idempotent_request_once
    calls = 0
    server = start_server do |_request|
      calls += 1
      calls == 1 ? ->(socket) { socket.close } : [200, {}, '{"retried":true}']
    end
    assert_equal({ 'retried' => true }, quietly { EASY_HTTP.get(server.url) })
    assert_equal 2, server.requests.length
  end

  def test_row_a_url_without_a_scheme_uses_http
    server = json_server
    result = quietly { EASY_HTTP.get("127.0.0.1:#{server.port}/noscheme?a=1") }
    assert_equal({ 'ok' => true }, result)
    assert_equal '/noscheme?a=1', last_request(server).target
  end

  def test_row_userinfo_in_the_url_is_ignored_and_not_sent
    server = json_server
    assert_equal({ 'ok' => true }, quietly { EASY_HTTP.get("http://me:pw@127.0.0.1:#{server.port}/u") })
    refute last_request(server).headers.key?('authorization')
  end

  def test_row_odd_options_are_ignored_never_raised
    server = json_server
    quietly do
      [nil, 'x', 5, [], { headers: 7 }, { body: Object.new }, { 'headers' => { 1 => 2 } }].each do |options|
        assert_equal({ 'ok' => true }, EASY_HTTP.post(server.url, options), options.inspect)
      end
      assert_equal({ 'ok' => true }, EASY_HTTP.get(server.url, headers: { "X\r\nInjected" => 'v', 'A' => "x\ny" }))
    end
    server.requests.each { |request| refute request.headers.key?('injected') }
  end

  def test_row_redirects_keep_the_method_and_follow_every_3xx_with_a_location
    [300, 301, 302, 303, 307, 308].each do |status|
      server = start_server do |request|
        request.path == '/from' ? [status, { 'Location' => '/to' }, ''] : [200, {}, '{"done":true}']
      end
      assert_equal({ 'done' => true }, quietly { EASY_HTTP.post(server.url('/from'), body: 'payload') }, status.to_s)
      assert_equal %w[POST POST], server.requests.map(&:method), status.to_s
      assert_equal %w[payload payload], server.requests.map(&:body), status.to_s
    end
  end

  def test_row_a_3xx_without_location_is_a_final_response
    server = start_server { |_request| [304, {}, ''] }
    assert_raises(Net::HTTPRetriableError) { quietly { EASY_HTTP.get(server.url) } }
    assert_equal 1, server.requests.length
  end

  def test_row_at_most_ten_requests_then_too_many_redirects
    server = start_server { |_request| [302, { 'Location' => '/again' }, ''] }
    error = assert_raises(ArgumentError) { quietly { EASY_HTTP.get(server.url) } }
    assert_equal 'too many HTTP redirects', error.message
    assert_equal 10, server.requests.length
  end

  def test_row_a_bad_redirect_location_is_a_uri_error
    server = start_server { |_request| [302, { 'Location' => 'http://exa mple.com/' }, ''] }
    assert_raises(URI::InvalidURIError) { quietly { EASY_HTTP.get(server.url) } }
  end

  def test_row_a_caller_accept_encoding_is_not_sent_and_gzip_is_decoded
    io = StringIO.new
    writer = Zlib::GzipWriter.new(io)
    writer.write('{"zipped":true}')
    writer.close
    server = start_server { |_request| [200, { 'Content-Encoding' => 'gzip' }, io.string] }
    result = quietly { EASY_HTTP.get(server.url, headers: { 'Accept-Encoding' => 'br' }) }
    assert_equal({ 'zipped' => true }, result)
    refute_equal 'br', last_request(server).headers['accept-encoding']
  end

  def test_row_a_body_on_get_is_not_sent
    server = json_server
    quietly { EASY_HTTP.get(server.url, body: { 'a' => 1 }) }
    assert_equal '', last_request(server).body
  end

  def test_row_request_type_is_the_way_to_delete_head_and_options
    server = json_server
    quietly do
      assert_equal({ 'ok' => true }, EASY_HTTP.request_type(Net::HTTP::Delete, server.url))
      assert_nil EASY_HTTP.request_type(Net::HTTP::Head, server.url)
      EASY_HTTP.request_type(Net::HTTP::Options, server.url, {})
    end
    assert_equal %w[DELETE HEAD OPTIONS], server.requests.map(&:method)
  end

  def request_class(name, has_body, response_has_body = true)
    Class.new(Net::HTTPRequest) do
      const_set(:METHOD, name)
      const_set(:REQUEST_HAS_BODY, has_body)
      const_set(:RESPONSE_HAS_BODY, response_has_body)
    end
  end

  def test_row_request_type_takes_any_net_http_request_class
    server = json_server
    quietly do
      assert_equal({ 'ok' => true }, EASY_HTTP.request_type(Net::HTTP::Trace, server.url('/t')))
      assert_equal({ 'ok' => true }, EASY_HTTP.request_type(Net::HTTP::Propfind, server.url('/p'), body: '<xml/>'))
      assert_equal({ 'ok' => true }, EASY_HTTP.request_type(Net::HTTP::Mkcol, server.url('/m')))
      assert_equal({ 'ok' => true }, EASY_HTTP.request_type(Class.new(Net::HTTP::Get), server.url('/g')))
      assert_equal({ 'ok' => true }, EASY_HTTP.request_type(request_class('PURGE', true), server.url('/x')))
    end
    assert_equal %w[TRACE PROPFIND MKCOL GET PURGE], server.requests.map(&:method)
  end

  def test_row_request_class_bodies_follow_request_has_body
    server = json_server
    output = capture_stderr do
      EASY_HTTP.request_type(Net::HTTP::Trace, server.url, body: 'dropped')
      EASY_HTTP.request_type(Net::HTTP::Propfind, server.url, body: 'kept')
      EASY_HTTP.request_type(request_class('PURGE', false), server.url, body: 'dropped')
      EASY_HTTP.request_type(request_class('LINKX', true), server.url, body: { 'a' => 1 })
    end
    assert_equal ['', 'kept', '', '{"a":1}'], server.requests.map(&:body)
    assert_match(/a request that has none \(GET, HEAD, TRACE/, output)
  end

  def test_row_response_bodies_follow_the_request_class
    server = json_server
    assert_nil quietly { EASY_HTTP.request_type(request_class('NOBODY', false, false), server.url) }
    assert_equal({ 'ok' => true }, quietly { EASY_HTTP.request_type(request_class('WITHBODY', false, true), server.url) })
  end

  def test_row_a_request_class_without_a_method_token_is_refused
    bad = [nil, 'GET', Object, Net::HTTPRequest, request_class('BAD METHOD', false), request_class(nil, false),
           request_class('A:B', false), request_class("X\r\nY", false), request_class(5, false)]
    bad.each do |klass|
      error = assert_raises(ArgumentError, klass.inspect) { EASY_HTTP.request_type(klass, 'http://127.0.0.1:1/') }
      assert_equal 'Http Method Not Found!', error.message
    end
  end

  def test_row_request_type_and_url_errors_come_in_0_0_1s_order
    assert_equal 'Http Method Not Found!', assert_raises(ArgumentError) { EASY_HTTP.request_type(String, 'x') }.message
    assert_equal 'Http Method Not Found!', assert_raises(ArgumentError) { EASY_HTTP.request_type(nil, nil) }.message
    assert_equal 'URL Not Found!', assert_raises(ArgumentError) { EASY_HTTP.get(nil) }.message
  end

  def test_row_the_old_constants_and_methods_exist
    assert_kind_of Class, Easy_http_Request::Request
    assert_kind_of Class, Send_request::Connection_Adapter
    assert_kind_of Class, Easy_http_Response::Http_response
    assert_includes EASY_HTTP.ancestors, Easy_http_Request
    assert_equal '{"a":1}', EASY_HTTP.new.body_parser('a' => 1)
    assert_equal '{}', EASY_HTTP.new.body_parser
  end

  def test_row_request_object_connects
    server = json_server
    request = Easy_http_Request::Request.new(Net::HTTP::Get, server.url, {})
    assert_equal({ 'ok' => true }, quietly { request.connect })
    assert_equal 'URL Not Found!', assert_raises(ArgumentError) { Easy_http_Request::Request.new(Net::HTTP::Get, nil) }.message
    assert_equal 'Http Method Not Found!', assert_raises(ArgumentError) { Easy_http_Request::Request.new(nil, nil) }.message
  end

  def test_row_connection_adapter_limit_allows_limit_minus_one_redirects
    server = start_server do |request|
      step = request.path[1..-1].to_i
      step < 3 ? [302, { 'Location' => "/#{step + 1}" }, ''] : [200, {}, '{"end":3}']
    end
    adapter = Send_request::Connection_Adapter
    assert_equal({ 'end' => 3 }, quietly { adapter.connect(Net::HTTP::Get, server.url('/0'), nil, 4) })
    error = assert_raises(ArgumentError) { quietly { adapter.connect(Net::HTTP::Get, server.url('/0'), nil, 3) } }
    assert_equal 'too many HTTP redirects', error.message
    before = server.requests.length
    assert_raises(ArgumentError) { adapter.connect(Net::HTTP::Get, server.url('/0'), nil, 0) }
    assert_equal before, server.requests.length
  end

  def redirecting_server(total)
    start_server do |request|
      step = request.path[1..-1].to_i
      step < total ? [302, { 'Location' => "/#{step + 1}" }, ''] : [200, {}, '{"end":true}']
    end
  end

  def connect(server, limit, path = '/0')
    quietly { Send_request::Connection_Adapter.connect(Net::HTTP::Get, server.url(path), nil, limit) }
  end

  # 0.0.1 checked `limit == 0` before each request and subtracted 1 only when it followed a redirect.
  def test_row_connection_adapter_limit_counts_down_lazily_as_0_0_1_did
    server = redirecting_server(2)
    assert_equal({ 'end' => true }, connect(server, 3))
    assert_equal({ 'end' => true }, connect(server, 3.0))
    assert_equal({ 'end' => true }, connect(server, 100))
    [2, 2.0, 1].each do |limit|
      error = assert_raises(ArgumentError, limit.to_s) { connect(server, limit) }
      assert_equal 'too many HTTP redirects', error.message
    end
  end

  def test_row_connection_adapter_limit_zero_raises_before_any_request
    server = redirecting_server(0)
    [0, 0.0].each do |limit|
      assert_equal 'too many HTTP redirects', assert_raises(ArgumentError) { connect(server, limit) }.message
    end
    assert_empty server.requests
  end

  def test_row_connection_adapter_limit_nil_fails_only_when_a_redirect_arrives
    assert_equal({ 'end' => true }, connect(redirecting_server(0), nil))
    assert_raises(NoMethodError) { connect(redirecting_server(1), nil) }
    assert_raises(NoMethodError) { connect(redirecting_server(1), '3') }
  end

  def test_row_connection_adapter_limits_that_never_reach_zero_follow_at_most_nine_redirects
    [3.5, -1, -2.5, Float::NAN].each do |limit|
      server = start_server { |_request| [302, { 'Location' => '/again' }, ''] }
      error = assert_raises(ArgumentError, limit.to_s) { connect(server, limit) }
      assert_equal 'too many HTTP redirects', error.message
      assert_equal 10, server.requests.length, limit.to_s
    end
    assert_equal({ 'end' => true }, connect(redirecting_server(9), -1))
  end

  def test_row_connection_adapter_with_a_negative_limit_follows_at_most_nine_redirects
    server = start_server { |_request| [302, { 'Location' => '/again' }, ''] }
    error = assert_raises(ArgumentError) do
      quietly { Send_request::Connection_Adapter.connect(Net::HTTP::Get, server.url, nil, -1) }
    end
    assert_equal 'too many HTTP redirects', error.message
    assert_equal 10, server.requests.length
  end

  def test_row_headers_with_invalid_or_non_ascii_compatible_encodings_are_dropped
    server = json_server
    output = capture_stderr do
      EASY_HTTP.get(server.url, headers: {
        "X-Bad".dup.force_encoding('UTF-8') => "\xFF".dup.force_encoding('UTF-8'),
        'X-Wide' => 'ok'.encode('UTF-16LE'),
        'X-Fine' => 'fine'.encode('UTF-8'),
        'X-Latin' => "caf\xE9".dup.force_encoding('ISO-8859-1'),
        'Accept-Encoding'.encode('UTF-16LE') => 'br',
        "\xFFname".dup.force_encoding('UTF-8') => 'v'
      })
    end
    headers = last_request(server).headers
    assert_equal 'fine', headers['x-fine']
    %w[x-bad x-wide].each { |name| refute headers.key?(name), name }
    assert_match(/header with an invalid name or value/, output)
  end

  def test_row_an_unparsable_url_is_an_invalid_uri_error_that_quotes_nothing
    url = 'http://user:s3cret@exa mple.com/p?token=abc'
    error = assert_raises(URI::InvalidURIError) { capture_stderr { EASY_HTTP.get(url) } }
    assert_equal 'invalid URL', error.message
    output = capture_stderr { EASY_HTTP.get(url) rescue nil }
    [error.message, output].each { |text| refute_match(/s3cret|token|user/, text) }
    error = assert_raises(URI::InvalidURIError) do
      capture_stderr { Send_request::Connection_Adapter.connect(Net::HTTP::Get, url, nil) }
    end
    assert_equal 'invalid URL', error.message
  end

  def test_row_facade_errors_never_quote_userinfo_or_query
    ['ftp://u:s3cret@127.0.0.1/p?token=abc', 'http://u:s3cret@/p?token=abc'].each do |url|
      error = assert_raises(URI::InvalidURIError, url) { capture_stderr { EASY_HTTP.get(url) } }
      refute_match(/s3cret|token/, error.message)
    end
  end

  def test_row_connection_adapter_with_limit_one_refuses_any_redirect
    server = start_server { |_request| [302, { 'Location' => '/next' }, ''] }
    error = assert_raises(ArgumentError) { quietly { Send_request::Connection_Adapter.connect(Net::HTTP::Get, server.url, nil, 1) } }
    assert_equal 'too many HTTP redirects', error.message
    assert_equal 1, server.requests.length
  end

  def test_row_a_body_that_cannot_be_converted_to_json_is_dropped
    server = json_server
    output = capture_stderr { EASY_HTTP.post(server.url, body: { 'a' => Float::NAN }) }
    assert_equal '', last_request(server).body
    assert_match(/cannot be converted to JSON/, output)
  end

  def test_row_the_old_require_paths_load
    %w[request/connection_adapter request/request_params response/response response/exception].each do |path|
      require "easy_http/#{path}"
    end
    assert defined?(Easy_http_Execption::STATUSES)
  end

  def test_row_connection_adapter_helpers
    adapter = Send_request::Connection_Adapter
    assert_equal 'http://example.com/x', quietly { adapter.normalize_url('example.com/x') }
    assert_equal 'https://example.com/x', adapter.normalize_url('https://example.com/x')
    assert_equal({ 'a' => 1 }, adapter.response_parser('{"a":1}'))
    assert_nil adapter.response_parser('nope')
  end

  def test_row_http_response
    assert_equal 'invalid response', assert_raises(ArgumentError) { Easy_http_Response::Http_response.new(nil) }.message
    response = Easy_http_Response::Http_response.new('[1]')
    assert_equal [1], response.parse_body
    assert_equal [1], response.rs_json
    assert_nil Easy_http_Response::Http_response.new('x').rs_json
  end

  def test_row_the_status_table_is_restored_and_frozen
    table = Easy_http_Execption::STATUSES
    assert table.frozen?
    assert_equal 'OK', table[200]
    assert_equal 'Not Found', table[404]
    assert_equal 'Network Authentication Required', table[511]
    assert_equal 100, table.keys.min
  end

  def test_row_the_proxy_is_whatever_net_http_start_would_use
    probe = Class.new(Net::HTTP) do
      def self.new(_host, _port = nil, proxy = nil, *_rest)
        throw :probe, proxy
      end
    end
    expected = catch(:probe) { probe.start('x.invalid') }
    proxy = start_server { |_request| [200, {}, '{"via":"proxy"}'] }
    with_env('http_proxy', proxy.url) do
      with_env('no_proxy', nil) do
        if expected == :ENV
          assert_equal({ 'via' => 'proxy' }, quietly { EASY_HTTP.get('http://easy-http-proxy-check.invalid/p') })
          assert_equal 'http://easy-http-proxy-check.invalid/p', last_request(proxy).target
        else
          assert_raises(SocketError) { quietly { EASY_HTTP.get('http://easy-http-proxy-check.invalid/p') } }
          assert_empty proxy.requests
        end
      end
    end
  end

  def test_row_requiring_easy_http_loads_cgi
    assert defined?(CGI)
    assert_equal 'a%26b', CGI.escape('a&b')
  end

  def test_row_nothing_is_written_to_stdout_and_notices_go_to_stderr
    server = json_server
    out = capture_stdout { capture_stderr { EASY_HTTP.get(server.url); EASY_HTTP.get("127.0.0.1:#{server.port}") } }
    assert_equal '', out
  end

  def test_row_https_is_verified_and_never_sent_in_cleartext
    secure = start_server(tls: Tls.identity) { |_request| OK_REPLY }
    assert_raises(OpenSSL::SSL::SSLError) { quietly { EASY_HTTP.get(secure.url) } }
    assert_empty secure.requests
  end

  def test_row_4xx_and_5xx_raise_net_http_errors_with_the_response
    server = start_server { |_request| [404, {}, 'missing'] }
    error = assert_raises(Net::HTTPExceptions) { quietly { EASY_HTTP.get(server.url) } }
    assert_equal 'missing', error.response.body
    assert_equal '404', error.response.code
  end

  def test_row_network_errors_are_the_raw_exceptions
    socket = TCPServer.new('127.0.0.1', 0)
    port = socket.addr[1]
    socket.close
    assert_raises(Errno::ECONNREFUSED) { quietly { EASY_HTTP.get("http://127.0.0.1:#{port}/") } }
  end

  def test_row_a_body_with_binary_or_non_utf_8_text_is_sent_as_utf_8_without_output
    server = json_server
    output = capture_stderr do
      with_deprecation_warnings(false) do
        EASY_HTTP.post(server.url, body: { 'page' => "caf\xC3\xA9".b, 'l' => "caf\xE9".dup.force_encoding('ISO-8859-1') })
      end
    end
    assert_equal '{"page":"café","l":"café"}'.b, last_request(server).body.b
    assert_equal '', output
  end

  def test_row_header_values_in_mixed_encodings_are_sent
    server = json_server
    headers = { 'X-L' => "caf\xE9".dup.force_encoding('ISO-8859-1'), 'X-U' => "caf\u00e9" }
    assert_equal({ 'ok' => true }, quietly { EASY_HTTP.get(server.url, headers: headers) })
    assert_equal "caf\xE9".b, last_request(server).headers['x-l'].b
    assert_equal "caf\u00e9".b, last_request(server).headers['x-u'].b
  end

  def test_row_calls_work_inside_a_trap_handler_wherever_net_http_does
    skip 'SIGUSR1 is not available' unless Signal.list.key?('USR1')
    server = json_server
    raw = run_in_trap('USR1') { Net::HTTP.get(URI(server.url('/raw'))) }
    result = nil
    capture_stderr do
      with_deprecation_warnings(true) do
        result = run_in_trap('USR1') { EASY_HTTP.get("127.0.0.1:#{server.port}/x", headers: { 'Bad Name' => 'v' }) }
      end
    end
    if raw.is_a?(Exception)
      assert_equal raw.class, result.class
      assert_equal raw.backtrace.first, result.backtrace.first # raised where the raw call raised, not by the gem
    else
      assert_equal({ 'ok' => true }, result)
    end
  end
end
