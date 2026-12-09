# frozen_string_literal: true

require_relative 'test_helper'

# EH-12 and EH-82: every String in a JSON body is converted to UTF-8 first, so the
# result is the same on every Ruby and json version, and nothing is printed.
class JsonBodyTest < EasyHttpTest
  CAFE = "café"

  def setup
    EasyHttpMaker::Deprecation.reset!
  end

  def teardown
    super
    EasyHttpMaker::Deprecation.reset!
  end

  def server
    @server ||= start_server { |_request| [200, { 'Content-Type' => 'application/json' }, '{"ok":true}'] }
  end

  def client
    EasyHttpMaker::Client.new
  end

  def sent_body
    last_request(server).body
  end

  def accepted_cases
    {
      'binary, valid UTF-8' => { 'page' => "caf\xC3\xA9".b },
      'binary, valid UTF-8 key' => { "caf\xC3\xA9".b => 1 },
      'ISO-8859-1' => { 'page' => "caf\xE9".dup.force_encoding('ISO-8859-1') },
      'ISO-8859-1 key' => { "caf\xE9".dup.force_encoding('ISO-8859-1') => 1 },
      'UTF-16LE' => { 'page' => CAFE.encode('UTF-16LE') },
      'nested' => { 'a' => [{ 'b' => ["caf\xC3\xA9".b, "caf\xE9".dup.force_encoding('ISO-8859-1')] }] },
      'UTF-8' => { 'page' => CAFE }
    }
  end

  def expected_json(name)
    return '{"café":1}' if name.include?('key')
    return '{"a":[{"b":["café","café"]}]}' if name == 'nested'
    '{"page":"café"}'
  end

  def rejected_cases
    {
      'binary, invalid UTF-8' => { 'page' => "\xFF\xFE".b },
      'invalid UTF-8' => { 'page' => "\xFF".dup.force_encoding('UTF-8') },
      'CP1252 undefined byte' => { 'page' => "\x81".dup.force_encoding('Windows-1252') },
      'invalid Shift_JIS' => { 'page' => "\x81\x20".dup.force_encoding('Shift_JIS') },
      'invalid key' => { "\xFF".b => 1 },
      'NaN' => { 'n' => Float::NAN },
      'Infinity' => [Float::INFINITY]
    }
  end

  def test_EH_12_the_client_converts_every_string_to_utf_8
    accepted_cases.each do |name, value|
      output = capture_stderr { client.post(server.url, json: value) }
      assert_equal expected_json(name).b, sent_body.b, name
      assert_equal '', output, name
    end
  end

  def test_EH_12_the_client_refuses_what_cannot_be_converted_with_fixed_text
    rejected_cases.each do |name, value|
      error = assert_raises(ArgumentError, name) { client.post(server.url, json: value) }
      assert_instance_of ArgumentError, error
      assert_equal 'json value cannot be converted to UTF-8 JSON', error.message, name
    end
    assert_empty server.requests
  end

  def test_EH_82_the_facade_sends_the_same_bytes_and_prints_nothing
    EasyHttpMaker::Deprecation.notice(:body_json) # use up the one notice, so a stray one would show
    accepted_cases.each do |name, value|
      output = capture_stderr { with_deprecation_warnings(false) { EASY_HTTP.post(server.url, body: value) } }
      assert_equal expected_json(name).b, sent_body.b, name
      assert_equal 'application/json', last_request(server).headers['content-type']
      assert_equal '', output, name
    end
  end

  def test_EH_82_the_facade_drops_what_cannot_be_converted_with_a_notice
    rejected_cases.each do |name, value|
      EasyHttpMaker::Deprecation.reset!
      before = server.requests.length
      output = capture_stderr do
        with_deprecation_warnings(false) { assert_equal({ 'ok' => true }, EASY_HTTP.post(server.url, body: value)) }
      end
      assert_equal '', last_request(server).body, name
      assert_equal before + 1, server.requests.length
      assert_match(/NOTICE: a body that cannot be converted to JSON was not sent/, output, name)
      refute_match(/FF|\\x/, output)
    end
  end

  def test_EH_12_a_string_body_is_not_converted
    client.post(server.url, body: "caf\xE9".b)
    assert_equal "caf\xE9".b, sent_body.b
  end

  def test_EH_82_body_parser_stays_0_0_1s_to_json
    assert_equal '{"a":1}', EASY_HTTP.new.body_parser('a' => 1)
  end

  def nested_array(levels)
    levels.times.inject(1) { |inner, _| [inner] }
  end

  def nested_hash(levels)
    levels.times.inject(1) { |inner, _| { 'k' => inner } }
  end

  def cyclic_array
    array = []
    array << array
    array
  end

  def cyclic_hash
    hash = {}
    hash['self'] = hash
    hash
  end

  def too_deep
    {
      'cyclic Array' => cyclic_array, 'cyclic Hash' => cyclic_hash, '5000 deep' => nested_array(5000),
      '5000 deep Hash' => nested_hash(5000), '101 levels' => nested_array(101), '101 Hash levels' => nested_hash(101)
    }
  end

  # json's default max_nesting is 100: what JSON.generate accepts is accepted, byte for byte.
  def test_EH_12_exactly_100_levels_are_accepted_as_json_generate_does
    [nested_array(100), nested_hash(100)].each do |value|
      client.post(server.url, json: value)
      assert_equal JSON.generate(value), sent_body
      EASY_HTTP.post(server.url, body: value)
      assert_equal JSON.generate(value), sent_body
    end
  end

  def test_EH_12_cyclic_and_too_deep_values_are_refused_by_the_client_without_stack_overflow
    assert_raises(JSON::NestingError) { JSON.generate(nested_array(101)) }
    too_deep.each do |name, value|
      error = assert_raises(ArgumentError, name) { client.post(server.url, json: value) }
      assert_equal 'json value cannot be converted to UTF-8 JSON', error.message, name
    end
    assert_empty server.requests
  end

  def test_EH_82_cyclic_and_too_deep_values_are_dropped_by_the_facade_with_a_notice
    too_deep.each do |name, value|
      EasyHttpMaker::Deprecation.reset!
      output = capture_stderr do
        with_deprecation_warnings(false) { assert_equal({ 'ok' => true }, EASY_HTTP.post(server.url, body: value)) }
      end
      assert_equal '', last_request(server).body, name
      assert_match(/cannot be converted to JSON/, output, name)
    end
  end
end
