# frozen_string_literal: true

require_relative 'test_helper'

class HeadersTest < EasyHttpTest
  def client
    @client ||= EasyHttpMaker::Client.new
  end

  def server
    @server ||= start_server { |_request| OK_REPLY }
  end

  def test_EH_30_invalid_names_are_rejected
    ['Bad Name', '', 'A:B', "A\r\nB", "A\nB", "A\0B", 'Ä'].each do |name|
      assert_raises(ArgumentError, name.inspect) { client.get(server.url, headers: { name => 'v' }) }
    end
    assert_empty server.requests
  end

  def test_EH_30_EH_A6_cr_lf_nul_in_values_are_rejected
    ["v\r\nInjected: 1", "v\nInjected: 1", "v\rx", "v\0x"].each do |value|
      error = assert_raises(ArgumentError) { client.get(server.url, headers: { 'X-A' => value }) }
      refute_includes error.message, 'Injected'
    end
    assert_empty server.requests
  end

  def test_EH_30_names_and_values_are_converted_with_to_s
    client.get(server.url, headers: { x_num: 42, 'X-Nil' => nil })
    assert_equal '42', last_request(server).headers['x_num']
    assert_equal '', last_request(server).headers['x-nil']
  end

  def test_EH_30_headers_must_be_a_hash
    assert_raises(ArgumentError) { client.get(server.url, headers: [%w[A b]]) }
  end

  def test_EH_30_duplicate_names_in_one_hash_keep_the_last
    client.get(server.url, headers: { 'x-a' => '1', 'X-A' => '2' })
    assert_equal '2', last_request(server).headers['x-a']
  end

  def test_EH_31_client_default_headers_are_validated_at_construction
    assert_raises(ArgumentError) { EasyHttpMaker::Client.new(headers: { 'Bad Name' => 'v' }) }
    assert_raises(ArgumentError) { EasyHttpMaker::Client.new(headers: { 'X-A' => "v\r\nB: c" }) }
  end

  def test_EH_A6_url_with_crlf_cannot_inject_headers
    assert_raises(EasyHttpMaker::InvalidURLError) { client.get("#{server.url}/a\r\nInjected: 1") }
    assert_empty server.requests
  end

  def test_EH_10_EH_30_mutating_a_default_header_string_after_construction_is_harmless
    name = String.new('X-A')
    value = String.new('ok')
    configured = EasyHttpMaker::Client.new(headers: { name => value })
    value << "\r\nInjected: 1"
    name << "\r\nInjected: 2"
    configured.get(server.url)
    headers = last_request(server).headers
    assert_equal 'ok', headers['x-a']
    assert_nil headers['injected']
  end

  def test_EH_30_messages_name_the_header_but_not_its_value
    error = assert_raises(ArgumentError) { client.get(server.url, headers: { 'X-Api-Key' => "s3cret\nx" }) }
    assert_includes error.message, 'X-Api-Key'
    refute_includes error.message, 's3cret'
  end

  def test_EH_30_invalid_or_non_ascii_compatible_encodings_raise_argument_error
    client = EasyHttpMaker::Client.new
    server = start_server { |_request| OK_REPLY }
    bad = [
      { 'X-A' => "\xFF".dup.force_encoding('UTF-8') },
      { 'X-A' => 'ok'.encode('UTF-16LE') },
      { 'X-A'.encode('UTF-16LE') => 'ok' },
      { "X-\xFF".dup.force_encoding('UTF-8') => 'ok' },
      { 'X-A' => "a\u3042".encode('UTF-16BE') }
    ]
    bad.each do |headers|
      error = assert_raises(ArgumentError, headers.inspect) { client.get(server.url, headers: headers) }
      assert_instance_of ArgumentError, error
      assert_match(/invalid header/, error.message)
      assert_raises(ArgumentError) { EasyHttpMaker::Client.new(headers: headers) }
    end
    assert_empty server.requests
  end

  def test_EH_30_valid_non_utf_8_ascii_compatible_values_are_sent
    server = start_server { |_request| OK_REPLY }
    EasyHttpMaker::Client.new.get(server.url, headers: { 'X-Latin' => 'abc'.dup.force_encoding('ISO-8859-1') })
    assert_equal 'abc', last_request(server).headers['x-latin']
  end

  # Net::HTTP joins the header block into one String and raises for mixed non-ASCII encodings.
  def mixed_headers
    {
      'ISO-8859-1 with UTF-8' => { 'X-L' => "caf\xE9".dup.force_encoding('ISO-8859-1'), 'X-U' => "caf\u00e9" },
      'binary with UTF-8' => { 'X-B' => "caf\xE9".b, 'X-U' => "caf\u00e9" },
      'Windows-1252 with binary and UTF-8' => { 'X-W' => "\x80".dup.force_encoding('Windows-1252'), 'X-B' => "\xFF".b,
                                                  'X-U' => "\u00e9" }
    }
  end

  def test_EH_30_values_in_different_encodings_are_sent_as_their_exact_bytes
    server = start_server { |_request| OK_REPLY }
    mixed_headers.each do |name, headers|
      EasyHttpMaker::Client.new.get(server.url, headers: headers)
      sent = last_request(server).headers
      headers.each { |key, value| assert_equal value.b, sent[key.downcase].b, "#{name} #{key}" }
    end
  end

  def test_EH_30_the_facade_sends_mixed_encodings_too
    server = start_server { |_request| [200, {}, '{"ok":true}'] }
    mixed_headers.each do |name, headers|
      assert_equal({ 'ok' => true }, capture_stderr_value { EASY_HTTP.get(server.url, headers: headers) }, name)
      sent = last_request(server).headers
      headers.each { |key, value| assert_equal value.b, sent[key.downcase].b, "#{name} #{key}" }
    end
  end

  def capture_stderr_value
    result = nil
    capture_stderr { result = yield }
    result
  end

  def test_EH_30_normalized_headers_are_frozen_binary_copies
    client = EasyHttpMaker::Client.new(headers: { 'X-A' => "caf\u00e9" })
    value = client.instance_variable_get(:@headers)['X-A']
    assert_equal Encoding::ASCII_8BIT, value.encoding
    assert value.frozen?
  end
end
