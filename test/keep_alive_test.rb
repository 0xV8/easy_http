# frozen_string_literal: true

require_relative 'test_helper'

# EH-47. Reuse is observed by counting the connections the servers accept.
class KeepAliveTest < EasyHttpTest
  def pooled(options = {})
    EasyHttpMaker::Client.new(**{ keep_alive: true }.merge(options))
  end

  # The idle connections a client holds (the pool's state; there is no public view).
  def idle_connections(client)
    pool = client.instance_variable_get(:@transport).instance_variable_get(:@pool)
    pool.instance_variable_get(:@order).length
  end

  def plain_server
    start_server { |_request| [200, { 'Content-Type' => 'text/plain' }, 'ok'] }
  end

  def test_EH_47_is_off_by_default_and_opens_a_connection_per_request
    server = plain_server
    client = EasyHttpMaker::Client.new
    3.times { client.get(server.url) }
    assert_equal 3, server.connections
  end

  def test_EH_47_reuses_one_connection_for_sequential_requests
    server = plain_server
    client = pooled
    3.times { assert_equal 'ok', client.get(server.url).body }
    assert_equal 1, server.connections
    assert_equal 3, server.requests.length
  end

  def test_EH_47_reuses_https_connections_too
    server = start_server(tls: Tls.identity) { |_request| OK_REPLY }
    client = pooled(ca_file: Tls.ca_file)
    3.times { client.get(server.url) }
    assert_equal 1, server.connections
  end

  def test_EH_47_pools_are_per_origin
    first = plain_server
    second = plain_server
    client = pooled
    2.times { [first, second].each { |server| client.get(server.url) } }
    assert_equal [1, 1], [first.connections, second.connections]
  end

  def test_EH_47_keeps_every_method_and_the_post_body_intact
    server = plain_server
    client = pooled
    client.post(server.url, body: 'a')
    client.put(server.url, body: 'b')
    client.get(server.url)
    assert_equal %w[POST PUT GET], server.requests.map(&:method)
    assert_equal ['a', 'b', ''], server.requests.map(&:body)
    assert_equal 1, server.connections
  end

  def test_EH_47_keeps_at_most_four_idle_connections_per_origin
    gate = Queue.new
    arrived = Queue.new
    server = start_server do |_request|
      arrived << true
      pop_bounded(gate)
      OK_REPLY
    end
    client = pooled
    run = lambda do |count|
      threads = Array.new(count) { Thread.new { client.get(server.url) } }
      count.times { pop_bounded(arrived) }
      count.times { gate << true }
      join_bounded(threads)
    end
    run.call(6)
    assert_equal 6, server.connections
    run.call(4)
    assert_equal 6, server.connections, 'four idle connections are reused'
    run.call(5)
    assert_equal 7, server.connections, 'only four were kept'
  end

  def test_EH_47_does_not_reuse_after_connection_close
    server = start_server { |_request| [200, { 'Connection' => 'close' }, 'bye'] }
    client = pooled
    2.times { assert_equal 'bye', client.get(server.url).body }
    assert_equal 2, server.connections
    assert_equal 0, idle_connections(client)
  end

  def test_EH_47_does_not_reuse_after_the_request_asked_for_connection_close
    server = plain_server
    client = pooled
    [{ 'Connection' => 'close' }, { 'Proxy-Connection' => 'Close' }, { 'Connection' => 'keep-alive, close' }].each do |headers|
      client.get(server.url, headers: headers)
      assert_equal 0, idle_connections(client), headers.inspect
    end
    assert_equal 3, server.connections
    client.get(server.url)
    assert_equal 1, idle_connections(client)
  end

  def test_EH_47_does_not_reuse_an_http_1_0_response
    server = start_server do |_request|
      ->(socket) { socket.write("HTTP/1.0 200 OK\r\nContent-Length: 2\r\n\r\nok") }
    end
    client = pooled
    2.times { client.get(server.url) }
    assert_equal 2, server.connections
    assert_equal 0, idle_connections(client)
  end

  def test_EH_47_reuses_an_http_1_0_response_that_asks_for_keep_alive
    server = start_server do |_request|
      lambda do |socket|
        socket.write("HTTP/1.0 200 OK\r\nConnection: keep-alive\r\nContent-Length: 2\r\n\r\nok")
        :keep_alive
      end
    end
    client = pooled
    client.get(server.url)
    assert_equal 1, idle_connections(client)
    2.times { client.get(server.url) }
    assert_equal 1, server.connections
  end

  # '/slow' holds the request open until the client closes the connection.
  def routed
    start_server do |request|
      case request.path
      when '/slow' then ->(socket) { socket.read(1) && nil }
      when '/big' then [200, {}, 'x' * 500_000]
      else [200, {}, 'ok']
      end
    end
  end

  # A failed request closes its connection (seen at the server) and leaves
  # nothing in the pool; the next requests use one new, pooled connection.
  def assert_discarded_after(client, server)
    client.get(server.url('/ok'))
    assert_equal 1, server.connections
    assert_equal 1, idle_connections(client)
    yield
    assert server.wait_closed(1), 'the failed connection was closed'
    assert_equal 0, idle_connections(client)
    2.times { client.get(server.url('/ok')) }
    assert_equal 2, server.connections
    assert_equal 1, idle_connections(client)
    assert_equal 1, server.closed_connections
  end

  def test_EH_47_discards_the_connection_after_a_timeout
    server = routed
    client = pooled(read_timeout: 0.3)
    assert_discarded_after(client, server) do
      # POST: Ruby 2.0 to 2.4 would retry an idempotent request after a timeout itself.
      assert_raises(EasyHttpMaker::TimeoutError) { client.post(server.url('/slow')) }
    end
  end

  def test_EH_47_discards_the_connection_after_a_deadline_cut
    server = routed
    client = pooled(deadline: 0.5)
    assert_discarded_after(client, server) do
      assert_raises(EasyHttpMaker::TimeoutError) { client.post(server.url('/slow')) }
    end
  end

  def test_EH_47_discards_the_connection_when_the_size_limit_stops_the_read
    server = routed
    client = pooled(max_response_bytes: 100)
    assert_discarded_after(client, server) do
      assert_raises(EasyHttpMaker::ResponseTooLarge) { client.get(server.url('/big')) }
    end
  end

  def test_EH_47_discards_the_connection_after_a_malformed_response
    server = start_server do |request|
      request.path == '/bad' ? ->(socket) { socket.write("garbage\r\n\r\n") && nil } : [200, {}, 'ok']
    end
    client = pooled
    assert_discarded_after(client, server) do
      assert_raises(EasyHttpMaker::ConnectionError) { client.post(server.url('/bad')) }
    end
  end

  # The second request is read and then dropped without a reply, as a server
  # does that closed the idle connection while the request was in flight.
  def dropping_second_request
    calls = 0
    start_server do |_request|
      calls += 1
      calls == 2 ? ->(socket) { socket.close } : [200, {}, "reply #{calls}"]
    end
  end

  def test_EH_47_retries_a_stale_idempotent_request_once_on_a_new_connection
    %w[get head put delete options].each do |verb|
      server = dropping_second_request
      client = pooled
      client.get(server.url)
      response = client.public_send(verb, server.url)
      assert_equal 200, response.status, verb
      assert_equal 2, server.connections, verb
      assert_equal 3, server.requests.length, verb
    end
  end

  def test_EH_47_does_not_retry_post_or_patch_on_a_stale_connection
    %w[post patch].each do |verb|
      server = dropping_second_request
      client = pooled
      client.get(server.url)
      assert_raises(EasyHttpMaker::ConnectionError, verb) { client.public_send(verb, server.url, body: 'x') }
      assert_equal 1, server.connections, verb
      assert_equal 2, server.requests.length, verb
      assert_equal 200, client.get(server.url).status
      assert_equal 2, server.connections, verb
    end
  end

  def test_EH_47_a_stale_retry_that_fails_too_raises_after_one_retry
    calls = 0
    server = start_server do |_request|
      calls += 1
      calls == 1 ? [200, {}, 'first'] : ->(socket) { socket.close }
    end
    client = pooled
    client.get(server.url)
    assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    # The reused connection, then one retry. Ruby 2.0 to 2.4: Net::HTTP's own retry, and ours must not add one.
    assert_equal 3, server.requests.length
    assert_equal 2, server.connections
    assert_equal 0, idle_connections(client)
  end

  # The response head was read when the body breaks off: not stale, so not retried.
  def test_EH_47_a_failure_after_response_bytes_is_not_retried
    calls = 0
    server = start_server do |_request|
      calls += 1
      calls == 1 ? [200, {}, 'first'] : ->(socket) { socket.write("HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nabc") && nil }
    end
    client = pooled
    client.get(server.url)
    assert_raises(EasyHttpMaker::ConnectionError) { client.get(server.url) }
    # Ruby 2.0 to 2.4: Net::HTTP itself retries an idempotent request after a cut-off body.
    assert_equal Net::HTTP.method_defined?(:max_retries=) ? 2 : 3, server.requests.length
  end

  # With two idle connections the retry must still open a new one, not take the other idle one.
  def test_EH_47_the_stale_retry_uses_a_new_connection_not_another_idle_one
    gate = Queue.new
    arrived = Queue.new
    phase = :warm
    server = start_server do |_request|
      if phase == :warm
        arrived << true
        pop_bounded(gate)
        [200, {}, 'warm']
      elsif phase == :drop
        phase = :done
        ->(socket) { socket.close }
      else
        [200, {}, 'again']
      end
    end
    client = pooled
    threads = Array.new(2) { Thread.new { client.get(server.url) } }
    2.times { pop_bounded(arrived) }
    2.times { gate << true }
    join_bounded(threads)
    assert_equal 2, idle_connections(client)
    phase = :drop
    assert_equal 200, client.get(server.url).status
    assert_equal 3, server.connections
  end

  def test_EH_47_a_stale_tls_connection_dropped_without_close_notify_is_retried
    calls = 0
    server = start_server(tls: Tls.identity) do |_request|
      calls += 1
      calls == 2 ? ->(socket) { socket.to_io.close } : [200, {}, "reply #{calls}"]
    end
    client = pooled(ca_file: Tls.ca_file)
    client.get(server.url)
    assert_equal 'reply 3', client.get(server.url).body
    assert_equal 2, server.connections
    assert_equal 3, server.requests.length
  end

  def test_EH_47_a_failure_on_a_new_connection_is_not_retried
    server = start_server { |_request| ->(socket) { socket.close } }
    assert_raises(EasyHttpMaker::ConnectionError) { pooled.get(server.url) }
    # Ruby 2.0 to 2.4: Net::HTTP retries an idempotent request on its own.
    assert_equal Net::HTTP.method_defined?(:max_retries=) ? 1 : 2, server.connections
  end

  def test_EH_47_a_refused_connection_leaves_nothing_in_the_pool
    socket = TCPServer.new('127.0.0.1', 0)
    port = socket.addr[1]
    socket.close
    client = pooled
    2.times { assert_raises(EasyHttpMaker::ConnectionError) { client.get("http://127.0.0.1:#{port}/") } }
    assert_nil client.close
  end

  def test_EH_47_the_retry_stays_within_the_deadline
    calls = 0
    server = start_server do |_request|
      calls += 1
      case calls
      when 1 then [200, {}, 'x']
      when 2 then ->(socket) { socket.close }
      else ->(socket) { sleep 3; socket.close }
      end
    end
    client = pooled(deadline: 1, read_timeout: 20)
    client.get(server.url)
    started = Time.now
    assert_raises(EasyHttpMaker::TimeoutError) { client.get(server.url) }
    assert_operator Time.now - started, :<, 2.5
    assert_equal 3, server.requests.length, 'the retry was sent'
  end

  def test_EH_47_close_closes_idle_connections_and_the_client_stays_usable
    server = plain_server
    client = pooled
    client.get(server.url)
    assert_nil client.close
    assert server.wait_closed(1), 'the idle connection was closed'
    assert_equal 0, idle_connections(client)
    client.get(server.url)
    assert_equal 2, server.connections
    client.get(server.url)
    assert_equal 2, server.connections
    client.close
    client.close
    assert server.wait_closed(2)
  end

  # Closing must also close the connections that have expired but were not swept yet.
  def test_EH_47_close_also_closes_expired_idle_connections
    server = plain_server
    client = pooled
    client.get(server.url)
    sleep 2.3
    client.close
    assert server.wait_closed(1), 'the expired idle connection was closed by close'
    assert_equal 0, idle_connections(client)
  end

  def test_EH_47_close_without_keep_alive_does_nothing
    assert_nil EasyHttpMaker::Client.new.close
  end

  # Waits for the idle limit (2 s) to pass; the event observed is the server seeing the close.
  def test_EH_47_expired_idle_connections_of_every_origin_are_closed_on_the_next_checkout
    idle = Array.new(3) { plain_server }
    client = pooled
    idle.each { |server| client.get(server.url) }
    assert_equal 3, idle_connections(client)
    sleep 2.3
    # Connection: close, so nothing is given back: only the checkout can have swept.
    trigger = start_server { |_request| [200, { 'Connection' => 'close' }, 'x'] }
    client.get(trigger.url)
    idle.each { |server| assert server.wait_closed(1), 'the expired idle connection was closed' }
    assert_equal 0, idle_connections(client)
    client.get(idle.first.url)
    assert_equal 2, idle.first.connections
  end

  def test_EH_47_expired_idle_connections_are_also_closed_when_a_connection_is_given_back
    quiet = plain_server
    client = pooled
    client.get(quiet.url)
    slow = start_server do |_request|
      sleep 2.4
      [200, {}, 'late']
    end
    client.get(slow.url)
    assert quiet.wait_closed(1), 'the expired idle connection was closed'
    assert_equal 1, idle_connections(client)
  end

  def test_EH_47_at_most_four_connections_stay_idle_per_origin
    gate = Queue.new
    arrived = Queue.new
    server = start_server do |_request|
      arrived << true
      pop_bounded(gate)
      OK_REPLY
    end
    client = pooled
    threads = Array.new(6) { Thread.new { client.get(server.url) } }
    6.times { pop_bounded(arrived) }
    6.times { gate << true }
    join_bounded(threads)
    assert_equal 4, idle_connections(client)
    assert server.wait_closed(2), 'the two surplus connections were closed'
  end

  def forked_client_request(client, url)
    pid = fork do
      begin
        client.get(url)
        exit!(0)
      rescue StandardError
        exit!(1)
      end
    end
    status = wait_for_child(pid)
    assert_equal 0, status.exitstatus
  end

  def test_EH_47_a_forked_child_never_uses_the_parents_connections
    skip 'fork is not available' unless Process.respond_to?(:fork)
    server = plain_server
    client = pooled
    client.get(server.url)
    forked_client_request(client, server.url)
    assert_equal 2, server.connections, 'the child opened its own connection'
    client.get(server.url)
    assert_equal 2, server.connections, 'the parent connection survived the child'
  end

  # Over TLS a close by the child would send close_notify on the shared session,
  # which ends the parent's connection at the server.
  def test_EH_47_a_forked_child_never_shuts_down_the_parents_tls_connections
    skip 'fork is not available' unless Process.respond_to?(:fork)
    server = start_server(tls: Tls.identity) { |_request| OK_REPLY }
    client = pooled(ca_file: Tls.ca_file)
    client.get(server.url)
    forked_client_request(client, server.url)
    assert_equal 2, server.connections
    assert_equal 200, client.get(server.url).status
    assert_equal 2, server.connections, 'the parent TLS session was not shut down'
    assert_equal 3, server.requests.length
  end

  def test_EH_47_the_facade_and_module_helpers_never_keep_connections_alive
    server = plain_server
    require 'easy_http'
    capture_stderr { 3.times { EASY_HTTP.get(server.url) } }
    assert_equal 3, server.connections
    3.times { EasyHttpMaker.get(server.url) }
    assert_equal 6, server.connections
  end

  def test_EH_47_keep_alive_must_be_true_or_false
    [1, nil, 'yes'].each do |value|
      assert_raises(ArgumentError) { EasyHttpMaker::Client.new(keep_alive: value) }
    end
  end

  def test_EH_47_the_configuration_stays_frozen_and_inspect_hides_the_pool
    client = pooled
    assert client.frozen?
    assert_includes client.inspect, 'keep_alive=true'
  end

  def test_EH_47_concurrent_threads_share_the_pool_safely
    server = plain_server
    client = pooled
    threads = Array.new(8) { Thread.new { 5.times.map { client.get(server.url).body } } }
    join_bounded(threads)
    results = threads.map(&:value)
    assert_equal [['ok'] * 5] * 8, results
    assert_operator server.connections, :<=, 8
  end
end
