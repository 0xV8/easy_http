# frozen_string_literal: true

require_relative 'test_helper'

class ResponseTest < EasyHttpTest
  def fetch(status, headers = {}, body = '')
    server = start_server { |_request| [status, headers, body] }
    EasyHttpMaker::Client.new(max_redirects: 0).get(server.url('/r?secret=1'))
  end

  def test_EH_60_exposes_status_headers_body_url_and_raw
    response = fetch(200, { 'Content-Type' => 'text/plain', 'X-Multi' => %w[a b] }, 'hello')
    assert_equal 200, response.status
    assert_equal 'hello', response.body
    assert_match(%r{\Ahttp://127\.0\.0\.1:\d+/r\?secret=1\z}, response.url)
    assert_kind_of Net::HTTPResponse, response.raw
    assert_equal 'text/plain', response.headers['content-type']
    assert_equal 'a, b', response.headers['x-multi']
    assert_equal 'a, b', response.header('X-MULTI')
    assert_nil response.header('absent')
  end

  def test_EH_60_header_values_returns_every_raw_value
    response = fetch(200, { 'Set-Cookie' => ['a=1; Path=/', 'b=2'] })
    assert_equal ['a=1; Path=/', 'b=2'], response.header_values('set-cookie')
    assert_equal [], response.header_values('absent')
  end

  def test_EH_60_empty_body_is_an_empty_string
    [fetch(204), fetch(200)].each { |response| assert_equal '', response.body }
    assert_equal 204, fetch(204).status
  end

  def test_EH_61_status_predicates
    {
      200 => :success?, 204 => :success?, 302 => :redirect?, 404 => :client_error?, 500 => :server_error?
    }.each do |status, predicate|
      response = fetch(status)
      %i[success? redirect? client_error? server_error?].each do |name|
        assert_equal name == predicate, response.public_send(name), "#{status} #{name}"
      end
    end
  end

  def test_EH_62_EH_A10_json_parses_the_body
    assert_equal({ 'a' => [1, nil, true] }, fetch(200, {}, '{"a":[1,null,true]}').json)
    assert_equal 3, fetch(200, {}, '3').json
    assert_equal 'é', fetch(200, {}, '"é"').json
  end

  def test_EH_62_duplicate_keys_do_not_fail
    assert_equal({ 'a' => 2 }, fetch(200, {}, '{"a":1,"a":2}').json)
  end

  def test_EH_62_json_does_not_create_additions
    parsed = fetch(200, {}, '{"json_class":"String","raw":[97]}').json
    assert_instance_of Hash, parsed
  end

  def test_EH_62_unparsable_bodies_raise_parse_error
    ['', 'not json', '{"a":', "\xff\xfe{}", '[1,]'].each do |body|
      error = assert_raises(EasyHttpMaker::ParseError, body.inspect) { fetch(200, {}, body).json }
      refute_includes error.message, 'not json'
    end
  end

  def test_EH_62_parse_error_keeps_the_original
    error = assert_raises(EasyHttpMaker::ParseError) { fetch(200, {}, '{"a":').json }
    assert_kind_of JSON::ParserError, error.original
  end

  def test_EH_63_raise_for_status
    client_error = assert_raises(EasyHttpMaker::ClientError) { fetch(404, {}, 'gone').raise_for_status! }
    assert_equal 404, client_error.response.status
    assert_equal 'gone', client_error.response.body
    refute_includes client_error.message, 'secret'
    server_error = assert_raises(EasyHttpMaker::ServerError) { fetch(503).raise_for_status! }
    assert_equal 503, server_error.response.status
    ok = fetch(200)
    assert_same ok, ok.raise_for_status!
    redirect = fetch(302)
    assert_same redirect, redirect.raise_for_status!
  end

  def test_EH_64_inspect_hides_body_headers_and_query
    response = fetch(200, { 'X-Token' => 'tok' }, 'sensitive')
    assert_match(%r{\A#<EasyHttpMaker::Response 200 http://127\.0\.0\.1:\d+/r>\z}, response.inspect)
  end

  def text_of(body, content_type = nil)
    headers = content_type ? { 'Content-Type' => content_type } : {}
    fetch(200, headers, body).text
  end

  def test_EH_65_text_is_utf_8_and_body_stays_raw
    response = fetch(200, { 'Content-Type' => 'text/plain' }, "caf\u00e9")
    assert_equal Encoding::UTF_8, response.text.encoding
    assert_equal "caf\u00e9", response.text
    assert_equal Encoding::ASCII_8BIT, response.body.encoding
    assert_equal "caf\u00e9".bytes, response.body.bytes
  end

  def test_EH_65_text_converts_from_the_content_type_charset
    latin = "caf\xE9".dup.force_encoding('BINARY')
    assert_equal "caf\u00e9", text_of(latin, 'text/plain; charset=ISO-8859-1')
    assert_equal "caf\u00e9", text_of(latin, 'text/plain; CHARSET="iso-8859-1"')
    sjis = "\x93\xFA\x96\x7B".dup.force_encoding('BINARY')
    assert_equal "\u65E5\u672C", text_of(sjis, 'text/html;charset=Shift_JIS')
    utf16 = "h\u00ee".encode('UTF-16LE').force_encoding('BINARY')
    assert_equal "h\u00ee", text_of(utf16, 'text/plain; charset=utf-16le')
  end

  def test_EH_65_invalid_bytes_become_the_replacement_character
    assert_equal "a\uFFFDb", text_of("a\xFFb".dup.force_encoding('BINARY'))
    assert_equal "a\uFFFDb", text_of("a\xFFb".dup.force_encoding('BINARY'), 'text/plain; charset=utf-8')
    assert_equal "ok\uFFFD", text_of("ok\xE2\x82".dup.force_encoding('BINARY'))
  end

  def test_EH_65_unmappable_bytes_become_the_replacement_character
    assert_equal "a\uFFFDb", text_of("a\x81b".dup.force_encoding('BINARY'), 'text/plain; charset=windows-1252')
  end

  def test_EH_65_unknown_charsets_fall_back_to_utf_8
    assert_equal "caf\u00e9", text_of("caf\u00e9", 'text/plain; charset=no-such-charset')
    assert_equal 'x', text_of('x', 'text/plain; charset=')
    assert_equal 'x', text_of('x', 'text/plain; charset=utf-7x')
  end

  def test_EH_65_charsets_without_a_converter_fall_back_to_utf_8
    assert_equal "caf\u00e9", text_of("caf\u00e9", 'text/plain; charset=UTF-7')
  end

  def test_EH_65_empty_body_and_a_new_string_each_time
    assert_equal '', text_of('')
    response = fetch(200, {}, 'abc')
    refute_same response.text, response.text
    assert_equal 'abc', response.text
  end
end
