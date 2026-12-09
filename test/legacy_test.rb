# frozen_string_literal: true

require 'rbconfig'
require_relative 'test_helper'

class LegacyTest < EasyHttpTest
  def setup
    EasyHttpMaker::Deprecation.reset!
    @stderr = nil
  end

  def teardown
    super
    EasyHttpMaker::Deprecation.reset!
  end

  # Runs the block without letting the deprecation notice reach the console.
  def quietly(&block)
    result = nil
    capture_stderr { result = block.call }
    result
  end

  def json_server
    @json_server ||= start_server { |_request| [200, { 'Content-Type' => 'application/json' }, '{"ok":true}'] }
  end

  def test_EH_80_all_four_verbs_take_a_positional_options_hash
    %w[get post put patch].each do |verb|
      assert_equal({ 'ok' => true }, quietly { EASY_HTTP.public_send(verb, json_server.url('/v'), {}) }, verb)
      assert_equal({ 'ok' => true }, quietly { EASY_HTTP.public_send(verb, json_server.url('/v')) }, verb)
    end
    assert_equal %w[GET GET POST POST PUT PUT PATCH PATCH], json_server.requests.map(&:method)
  end

  def test_EH_80_methods_do_not_take_keyword_arguments
    %w[get post put patch].each do |verb|
      parameters = EASY_HTTP.method(verb).parameters.map(&:first)
      assert_empty parameters & %i[key keyreq keyrest], verb
    end
  end

  def test_EH_81_notice_is_written_once_to_stderr
    output = capture_stderr do
      EASY_HTTP.get(json_server.url)
      EASY_HTTP.get(json_server.url)
    end
    assert_equal "#{EasyHttpMaker::Deprecation::MESSAGE}\n", output
  end

  def test_EH_82_options_accept_string_and_symbol_keys
    quietly do
      EASY_HTTP.post(json_server.url, headers: { 'X-One' => '1' }, body: { 'a' => 1 })
      EASY_HTTP.post(json_server.url, 'headers' => { 'X-Two' => '2' }, 'body' => [1, 2])
    end
    first, second = json_server.requests
    assert_equal '1', first.headers['x-one']
    assert_equal '{"a":1}', first.body
    assert_equal 'application/json', first.headers['content-type']
    assert_equal '2', second.headers['x-two']
    assert_equal '[1,2]', second.body
  end

  def test_EH_82_string_body_is_sent_raw_and_nil_body_is_omitted
    quietly do
      EASY_HTTP.put(json_server.url, body: 'a=b', headers: { 'Content-Type' => 'text/plain' })
      EASY_HTTP.put(json_server.url, body: nil)
      EASY_HTTP.put(json_server.url, nil)
    end
    assert_equal ['a=b', '', ''], json_server.requests.map(&:body)
    assert_equal 'text/plain', json_server.requests.first.headers['content-type']
  end

  def test_EH_82_unknown_keys_are_ignored
    assert_equal({ 'ok' => true }, quietly { EASY_HTTP.get(json_server.url, timeout: 1, foo: :bar) })
  end

  def test_EH_82_invalid_options
    assert_raises(ArgumentError) { quietly { EASY_HTTP.post(json_server.url, body: 12) } }
    assert_raises(ArgumentError) { quietly { EASY_HTTP.post(json_server.url, 'not a hash') } }
    assert_empty json_server.requests
  end

  def test_EH_82_nil_url_message
    error = assert_raises(ArgumentError) { quietly { EASY_HTTP.get(nil) } }
    assert_equal 'URL Not Found!', error.message
  end

  # OpenSSL builds its default certificate store once, when it is loaded, so
  # trusting the runtime test CA needs a fresh process with SSL_CERT_FILE set.
  def test_EH_83_urls_without_a_scheme_default_to_https
    secure = start_server(tls: Tls.identity) { |_request| [200, {}, 'over tls'] }
    script = 'require "easy_http"; print EASY_HTTP.get(ARGV[0])'
    output = IO.popen({ 'SSL_CERT_FILE' => Tls.ca_file }, [RbConfig.ruby, '-I', LIB_DIR, '-e', script,
                                                          "127.0.0.1:#{secure.port}/plain"], err: File::NULL, &:read)
    assert_equal 'over tls', output
    assert_equal '/plain', last_request(secure).path
  end

  def test_EH_83_the_https_default_is_verified
    secure = start_server(tls: Tls.identity) { |_request| OK_REPLY }
    assert_raises(OpenSSL::SSL::SSLError) { quietly { EASY_HTTP.get("127.0.0.1:#{secure.port}/") } }
    assert_empty secure.requests
  end

  def test_EH_83_explicit_schemes_are_kept
    assert_equal({ 'ok' => true }, quietly { EASY_HTTP.get(json_server.url.sub('http://', 'HTTP://')) })
    assert_equal({ 'ok' => true }, quietly { EASY_HTTP.get(URI(json_server.url)) })
  end

  def test_EH_84_follows_up_to_ten_redirects
    server = start_server do |request|
      step = request.path[1..-1].to_i
      step < 10 ? [302, { 'Location' => "/#{step + 1}" }, ''] : [200, {}, 'ten']
    end
    assert_equal 'ten', quietly { EASY_HTTP.get(server.url('/0')) }
  end

  def test_EH_85_response_body_interpretation
    {
      '' => nil,
      '{"a":1}' => { 'a' => 1 },
      "  \n[1, 2]" => [1, 2],
      '{broken' => '{broken',
      '[1,' => '[1,',
      'plain text' => 'plain text',
      '<html>x</html>' => '<html>x</html>',
      '42' => '42'
    }.each do |body, expected|
      server = start_server { |_request| [200, {}, body] }
      actual = quietly { EASY_HTTP.get(server.url) }
      expected.nil? ? assert_nil(actual) : assert_equal(expected, actual, body.inspect)
    end
  end

  def test_EH_A10_non_json_success_returns_the_body
    server = start_server { |_request| [200, { 'Content-Type' => 'text/html' }, '<p>hi</p>'] }
    assert_equal '<p>hi</p>', quietly { EASY_HTTP.get(server.url) }
  end

  def test_EH_86_EH_A12_error_statuses_raise_net_http_errors
    client_error = Net.const_defined?(:HTTPClientException) ? Net::HTTPClientException : Net::HTTPServerException
    {
      404 => client_error, 500 => Net::HTTPFatalError, 302 => Net::HTTPRetriableError
    }.each do |status, expected|
      server = start_server { |_request| [status, {}, 'x'] }
      error = assert_raises(Net::HTTPExceptions) { quietly { EASY_HTTP.get(server.url) } }
      assert_equal status.to_s, error.response.code
      assert_kind_of expected, error
    end
  end

  def test_EH_87_network_errors_surface_as_the_original_exception
    socket = TCPServer.new('127.0.0.1', 0)
    port = socket.addr[1]
    socket.close
    assert_raises(Errno::ECONNREFUSED) { quietly { EASY_HTTP.get("http://127.0.0.1:#{port}/") } }
  end

  def test_EH_87_redirect_loops_become_argument_error
    server = start_server { |_request| [302, { 'Location' => '/loop' }, ''] }
    error = assert_raises(ArgumentError) { quietly { EASY_HTTP.get(server.url) } }
    assert_equal 'too many HTTP redirects', error.message
    assert_equal 11, server.requests.length
  end

  def test_EH_87_invalid_urls_become_uri_errors
    error = assert_raises(URI::InvalidURIError) { quietly { EASY_HTTP.get('ftp://127.0.0.1/') } }
    assert_match(/scheme/, error.message)
    assert_raises(URI::InvalidURIError) { quietly { EASY_HTTP.get('http://exa mple.com/') } }
  end

  def test_EH_87_other_gem_errors_propagate
    server = start_server { |_request| [302, { 'Location' => 'ftp://example.com/' }, ''] }
    assert_raises(EasyHttpMaker::RedirectError) { quietly { EASY_HTTP.get(server.url) } }
    assert_raises(EasyHttpMaker::ResponseTooLarge) do
      big = start_server { |_request| [200, {}, 'x' * (11 * 1024 * 1024)] }
      quietly { EASY_HTTP.get(big.url) }
    end
  end

  def test_EH_A7_EH_88_nothing_is_written_to_stdout
    out = capture_stdout do
      quietly do
        EASY_HTTP.get(json_server.url)
        EASY_HTTP.post(json_server.url, body: { 'a' => 1 })
        EasyHttpMaker::Client.new.get(json_server.url).json
      end
    end
    assert_equal '', out
  end

  def test_EH_A5_concurrent_calls_do_not_see_each_others_urls
    server = start_server { |request| [200, { 'Content-Type' => 'application/json' }, %({"path":"#{request.path}"})] }
    quietly do
      results = Array.new(12) { |index| Thread.new { [index, EASY_HTTP.get(server.url("/t#{index}"))['path']] } }.map(&:value)
      results.each { |index, path| assert_equal "/t#{index}", path }
    end
  end

  def cause_chain(error)
    chain = []
    while error && chain.length < 10
      chain << error
      error = error.respond_to?(:cause) ? error.cause : nil
    end
    chain
  end

  def test_EH_87_re_raised_original_errors_have_a_finite_cause_chain
    socket = TCPServer.new('127.0.0.1', 0)
    port = socket.addr[1]
    socket.close
    error = assert_raises(Errno::ECONNREFUSED) { quietly { EASY_HTTP.get("http://127.0.0.1:#{port}/") } }
    assert_operator cause_chain(error).length, :<, 10
    assert_equal cause_chain(error).uniq.length, cause_chain(error).length
  end

  def test_EH_87_replacement_errors_have_no_cause
    loop_server = start_server { |_request| [302, { 'Location' => '/loop' }, ''] }
    errors = [
      assert_raises(ArgumentError) { quietly { EASY_HTTP.get(loop_server.url) } },
      assert_raises(URI::InvalidURIError) { quietly { EASY_HTTP.get('http://exa mple.com/?t=s3cret') } }
    ]
    errors.each { |error| assert_nil error.cause if error.respond_to?(:cause) }
  end
end
