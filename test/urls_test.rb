# frozen_string_literal: true

require_relative 'test_helper'

class UrlsTest < EasyHttpTest
  def client
    @client ||= EasyHttpMaker::Client.new
  end

  def server
    @server ||= start_server { |_request| OK_REPLY }
  end

  def assert_invalid(url)
    assert_raises(EasyHttpMaker::InvalidURLError, url.inspect) { client.get(url) }
    assert_empty server.requests
  end

  def test_EH_20_unparsable_urls
    error = assert_raises(EasyHttpMaker::InvalidURLError) { client.get('http://exa mple.com/') }
    assert_kind_of URI::InvalidURIError, error.original
  end

  def test_EH_20_wrong_types
    [nil, 42, :sym, URI('mailto:a@b.c'), URI::Generic.build(scheme: 'http', host: 'x')].each { |url| assert_invalid(url) }
  end

  def test_EH_20_scheme_must_be_http_or_https
    ['ftp://127.0.0.1/', 'file:///etc/passwd', '127.0.0.1:80/x', '/relative', 'javascript:alert(1)'].each { |url| assert_invalid(url) }
  end

  def test_EH_20_host_is_required
    ['http:///path', 'http://:80/'].each { |url| assert_invalid(url) }
  end

  def test_EH_20_userinfo_is_rejected
    ["http://user:pass@127.0.0.1:#{server.port}/", "http://user@127.0.0.1:#{server.port}/"].each { |url| assert_invalid(url) }
    assert_invalid(URI("http://user:pass@127.0.0.1:#{server.port}/"))
  end

  def test_EH_20_fragment_is_dropped
    response = client.get("#{server.url('/p?x=1')}#frag")
    assert_equal '/p?x=1', last_request(server).target
    assert_equal server.url('/p?x=1'), response.url
  end

  def test_EH_20_uri_objects_are_accepted
    original = URI(server.url('/obj'))
    assert_equal 200, client.get(original).status
    assert_equal '/obj', last_request(server).path
    assert_equal server.url('/obj'), original.to_s, 'the caller URI must not be modified'
  end

  def test_EH_20_scheme_is_case_insensitive
    assert_equal 200, client.get(server.url('/c').sub('http', 'HTTP')).status
  end

  def test_EH_20_empty_path_becomes_slash
    client.get("http://127.0.0.1:#{server.port}")
    assert_equal '/', last_request(server).path
  end
end
