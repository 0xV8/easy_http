# frozen_string_literal: true

require_relative 'test_helper'

class RequestsTest < EasyHttpTest
  def client
    @client ||= EasyHttpMaker::Client.new
  end

  def server
    @server ||= start_server { |_request| OK_REPLY }
  end

  def test_EH_11_every_verb_reaches_the_server
    %w[get head delete options post put patch].each { |verb| client.public_send(verb, server.url('/v')) }
    assert_equal %w[GET HEAD DELETE OPTIONS POST PUT PATCH], server.requests.map(&:method)
  end

  def test_EH_A13_delete_and_head_are_supported
    assert_equal 200, client.delete(server.url).status
    head = client.head(server.url)
    assert_equal 200, head.status
    assert_equal '', head.body
  end

  def test_EH_11_request_accepts_strings_and_symbols_in_any_case
    client.request(:get, server.url)
    client.request('Put', server.url)
    client.request('PATCH', server.url)
    assert_equal %w[GET PUT PATCH], server.requests.map(&:method)
  end

  def test_EH_11_unsupported_methods_are_rejected
    ['TRACE', 'CONNECT', '', nil, 'GET /'].each do |method|
      assert_raises(ArgumentError) { client.request(method, server.url) }
    end
    assert_empty server.requests
  end

  def test_EH_12_json_body
    client.post(server.url, json: { 'a' => [1, 2], 'b' => nil })
    request = last_request(server)
    assert_equal '{"a":[1,2],"b":null}', request.body
    assert_equal 'application/json', request.headers['content-type']
  end

  def test_EH_12_json_scalar
    client.post(server.url, json: 'text')
    assert_equal '"text"', last_request(server).body
  end

  def test_EH_12_form_body_from_hash_and_pairs
    client.post(server.url, form: { 'a' => 'x y', 'b' => '&' })
    assert_equal 'a=x+y&b=%26', last_request(server).body
    assert_equal 'application/x-www-form-urlencoded', last_request(server).headers['content-type']
    client.put(server.url, form: [%w[k 1], %w[k 2]])
    assert_equal 'k=1&k=2', last_request(server).body
  end

  def test_EH_12_raw_body
    client.patch(server.url, body: "raw\x00bytes")
    assert_equal "raw\x00bytes", last_request(server).body
    assert_equal 'application/octet-stream', last_request(server).headers['content-type']
  end

  def test_EH_12_content_type_header_wins
    client.post(server.url, json: {}, headers: { 'content-type' => 'application/vnd.api+json' })
    assert_equal 'application/vnd.api+json', last_request(server).headers['content-type']
  end

  def test_EH_12_at_most_one_body_option
    assert_raises(ArgumentError) { client.post(server.url, json: {}, form: {}) }
    assert_raises(ArgumentError) { client.post(server.url, json: {}, body: 'x') }
    assert_raises(ArgumentError) { client.post(server.url, form: {}, body: 'x') }
    assert_empty server.requests
  end

  def test_EH_12_body_must_be_a_string
    assert_raises(ArgumentError) { client.post(server.url, body: 12) }
  end

  def test_EH_12_form_must_be_a_hash_or_array
    assert_raises(ArgumentError) { client.post(server.url, form: 'a=b') }
  end

  def test_EH_A9_post_sends_body_and_custom_headers
    client.post(server.url('/submit'), json: { 'k' => 'v' }, headers: { 'X-Custom' => 'yes', 'Accept' => 'application/json' })
    request = last_request(server)
    assert_equal 'POST', request.method
    assert_equal '{"k":"v"}', request.body
    assert_equal 'yes', request.headers['x-custom']
    assert_equal 'application/json', request.headers['accept']
  end

  def test_EH_A9_post_without_body_sends_an_empty_body
    client.post(server.url)
    assert_equal '', last_request(server).body
  end

  def test_EH_21_query_from_hash_and_pairs
    client.get(server.url('/q'), query: { 'a' => 'b c', 'd' => 1 })
    assert_equal 'a=b+c&d=1', last_request(server).query
    client.get(server.url('/q'), query: [%w[x 1], %w[x 2]])
    assert_equal 'x=1&x=2', last_request(server).query
  end

  def test_EH_21_query_is_appended_to_an_existing_query
    client.get(server.url('/q?fixed=1'), query: { 'a' => '2' })
    assert_equal 'fixed=1&a=2', last_request(server).query
  end

  def test_EH_21_empty_query_changes_nothing
    client.get(server.url('/q?fixed=1'), query: {})
    assert_equal 'fixed=1', last_request(server).query
    client.get(server.url('/plain'), query: {})
    assert_nil last_request(server).query
  end

  def test_EH_21_query_must_be_a_hash_or_array
    assert_raises(ArgumentError) { client.get(server.url, query: 'a=b') }
  end

  def test_EH_13_module_helpers_use_a_default_client
    %w[get head delete options].each { |verb| EasyHttpMaker.public_send(verb, server.url('/h'), query: { 'v' => verb }) }
    %w[post put patch].each { |verb| EasyHttpMaker.public_send(verb, server.url('/h'), json: { 'v' => verb }) }
    EasyHttpMaker.request(:get, server.url('/r'), headers: { 'X-R' => '1' })
    assert_equal %w[GET HEAD DELETE OPTIONS POST PUT PATCH GET], server.requests.map(&:method)
    assert_equal 'v=get', server.requests.first.query
    assert_equal '{"v":"patch"}', server.requests[6].body
    assert_equal '1', last_request(server).headers['x-r']
  end

  def test_EH_14_default_user_agent
    client.get(server.url)
    assert_equal "easy_http_maker/#{EasyHttpMaker::VERSION}", last_request(server).headers['user-agent']
  end

  def test_EH_14_client_headers_are_merged_under_request_headers_case_insensitively
    configured = EasyHttpMaker::Client.new(headers: { 'X-Team' => 'a', 'user-agent' => 'custom/1', 'X-Keep' => 'k' })
    configured.get(server.url, headers: { 'x-team' => 'b' })
    headers = last_request(server).headers
    assert_equal 'b', headers['x-team']
    assert_equal 'custom/1', headers['user-agent']
    assert_equal 'k', headers['x-keep']
  end
end
