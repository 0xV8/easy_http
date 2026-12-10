# frozen_string_literal: true

require_relative 'test_helper'

class RedirectsTest < EasyHttpTest
  def client(options = {})
    EasyHttpMaker::Client.new(**options)
  end

  def redirecting(status, location, body = '')
    start_server do |request|
      request.path == '/start' ? [status, { 'Location' => location }, body] : [200, {}, "arrived #{request.method}"]
    end
  end

  def test_EH_50_all_five_statuses_are_followed
    [301, 302, 303, 307, 308].each do |status|
      server = redirecting(status, '/end')
      response = client.get(server.url('/start'))
      assert_equal 200, response.status, status.to_s
      assert_equal server.url('/end'), response.url
    end
  end

  def test_EH_A11_relative_locations_are_resolved
    server = start_server do |request|
      case request.path
      when '/a/start' then [302, { 'Location' => 'next?x=1' }, '']
      when '/a/next' then [302, { 'Location' => '../up' }, '']
      when '/up' then [302, { 'Location' => '/abs' }, '']
      when '/abs' then [302, { 'Location' => '  //127.0.0.1:0/ignored '.sub(':0', ":#{@port}") }, '']
      else [200, {}, request.target]
      end
    end
    @port = server.port
    response = client.get(server.url('/a/start'))
    assert_equal '/ignored', response.body
    assert_equal %w[/a/start /a/next /up /abs /ignored], server.requests.map(&:path)
    assert_equal 'x=1', server.requests[1].query
  end

  def test_EH_50_max_redirects_zero_returns_the_redirect
    server = redirecting(302, '/end')
    response = client(max_redirects: 0).get(server.url('/start'))
    assert_equal 302, response.status
    assert_equal '/end', response.header('location')
    assert_equal 1, server.requests.length
  end

  def test_EH_50_redirect_without_location_is_returned
    server = start_server { |_request| [302, {}, 'nowhere'] }
    response = client.get(server.url)
    assert_equal 302, response.status
    assert_equal 'nowhere', response.body
  end

  def test_EH_50_other_3xx_statuses_are_not_followed
    [300, 304, 305].each do |status|
      server = start_server { |_request| [status, { 'Location' => '/end' }, ''] }
      assert_equal status, client.get(server.url).status
      assert_equal 1, server.requests.length
    end
  end

  def test_EH_50_exactly_max_redirects_hops_are_allowed
    server = start_server do |request|
      step = request.path[1..-1].to_i
      step < 2 ? [302, { 'Location' => "/#{step + 1}" }, ''] : [200, {}, 'done']
    end
    assert_equal 'done', client(max_redirects: 2).get(server.url('/0')).body
    assert_raises(EasyHttpMaker::TooManyRedirects) { client(max_redirects: 1).get(server.url('/0')) }
  end

  def test_EH_A3_redirect_loops_stop
    server = start_server { |_request| [302, { 'Location' => '/loop' }, ''] }
    error = assert_raises(EasyHttpMaker::TooManyRedirects) { client(max_redirects: 3).get(server.url('/loop?token=s')) }
    assert_kind_of EasyHttpMaker::RedirectError, error
    refute_includes error.message, 'token'
    assert_equal 4, server.requests.length
  end

  def test_EH_51_invalid_locations
    ['http://[bad', 'ftp://127.0.0.1/x', 'mailto:a@b.c', 'http://user:pw@127.0.0.1/', 'http:///nohost', 'a b', 'file:///etc'].each do |location|
      server = redirecting(302, location)
      assert_raises(EasyHttpMaker::RedirectError, location) { client.get(server.url('/start')) }
    end
  end

  def test_EH_51_invalid_location_keeps_the_original_error
    server = redirecting(302, 'http://[bad')
    error = assert_raises(EasyHttpMaker::RedirectError) { client.get(server.url('/start')) }
    assert_kind_of URI::Error, error.original
  end

  def test_EH_51_https_to_http_downgrade_is_refused
    plain = start_server { |_request| OK_REPLY }
    secure = start_server(tls: Tls.identity) { |_request| [302, { 'Location' => plain.url }, ''] }
    error = assert_raises(EasyHttpMaker::RedirectError) { client(ca_file: Tls.ca_file).get(secure.url) }
    assert_match(/https to http/, error.message)
    assert_empty plain.requests
  end

  def test_EH_51_http_to_https_upgrade_is_followed
    secure = start_server(tls: Tls.identity) { |_request| [200, {}, 'secure'] }
    plain = start_server { |_request| [301, { 'Location' => secure.url }, ''] }
    response = client(ca_file: Tls.ca_file).get(plain.url)
    assert_equal 'secure', response.body
    assert_equal secure.url, response.url
  end

  def sensitive_headers
    { 'Authorization' => 'Bearer t', 'Cookie' => 'a=b', 'Proxy-Authorization' => 'Basic x', 'Host' => 'example.test',
      'X-Keep' => 'kept' }
  end

  def test_EH_52_EH_A3_credentials_are_dropped_on_the_first_cross_origin_hop
    target = start_server { |_request| OK_REPLY }
    origin = start_server { |request| request.path == '/start' ? [302, { 'Location' => target.url }, ''] : OK_REPLY }
    client.get(origin.url('/start'), headers: sensitive_headers)
    first = origin.requests.first.headers
    assert_equal 'Bearer t', first['authorization']
    assert_equal 'example.test', first['host']
    second = target.requests.first.headers
    %w[authorization cookie proxy-authorization].each { |name| assert_nil second[name], name }
    assert_equal "127.0.0.1:#{target.port}", second['host']
    assert_equal 'kept', second['x-keep']
  end

  def test_EH_52_same_origin_hops_keep_credentials
    server = redirecting(302, '/end')
    client.get(server.url('/start'), headers: sensitive_headers.reject { |name, _| name == 'Host' })
    assert_equal 'Bearer t', server.requests.last.headers['authorization']
    assert_equal 'a=b', server.requests.last.headers['cookie']
  end

  def test_EH_52_credentials_stay_dropped_when_the_chain_returns_to_the_origin
    other = start_server { |_request| [302, { 'Location' => @origin_back }, ''] }
    origin = start_server do |request|
      case request.path
      when '/start' then [302, { 'Location' => other.url }, '']
      else OK_REPLY
      end
    end
    @origin_back = origin.url('/back')
    client.get(origin.url('/start'), headers: { 'Authorization' => 'Bearer t' })
    assert_equal 'Bearer t', origin.requests.first.headers['authorization']
    assert_nil origin.requests.last.headers['authorization']
    assert_equal '/back', origin.requests.last.path
  end

  def test_EH_53_303_turns_post_and_put_into_get_without_body
    %w[post put patch delete].each do |verb|
      server = redirecting(303, '/end')
      client.public_send(verb, server.url('/start'), headers: { 'Content-Type' => 'text/plain' }, **(verb == 'delete' ? {} : { body: 'payload' }))
      second = server.requests.last
      assert_equal 'GET', second.method, verb
      assert_equal '', second.body
      assert_nil second.headers['content-type']
      assert_nil second.headers['content-length']
    end
  end

  def test_EH_53_303_keeps_head
    server = redirecting(303, '/end')
    client.head(server.url('/start'))
    assert_equal %w[HEAD HEAD], server.requests.map(&:method)
  end

  def test_EH_53_301_and_302_turn_post_into_get
    [301, 302].each do |status|
      server = redirecting(status, '/end')
      client.post(server.url('/start'), json: { 'a' => 1 })
      assert_equal %w[POST GET], server.requests.map(&:method)
      assert_equal '', server.requests.last.body
      assert_nil server.requests.last.headers['content-type']
    end
  end

  def test_EH_53_301_and_302_keep_other_methods
    server = redirecting(302, '/end')
    client.put(server.url('/start'), body: 'kept')
    assert_equal %w[PUT PUT], server.requests.map(&:method)
    assert_equal 'kept', server.requests.last.body
  end

  def test_EH_53_307_and_308_keep_method_and_body
    [307, 308].each do |status|
      server = redirecting(status, '/end')
      client.post(server.url('/start'), json: { 'a' => 1 })
      assert_equal %w[POST POST], server.requests.map(&:method)
      assert_equal '{"a":1}', server.requests.last.body
      assert_equal 'application/json', server.requests.last.headers['content-type']
    end
  end

  def test_EH_50_blank_location_counts_as_absent
    ['', '   '].each do |blank|
      server = start_server { |_request| [302, { 'Location' => blank }, 'stay'] }
      response = client.get(server.url)
      assert_equal 302, response.status
      assert_equal 1, server.requests.length
    end
  end
end
