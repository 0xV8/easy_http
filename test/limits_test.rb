# frozen_string_literal: true

require 'zlib'
require_relative 'test_helper'

class LimitsTest < EasyHttpTest
  def sleeper(seconds)
    lambda do |socket|
      sleep seconds
      socket.write(TestServer.response(200, {}, 'late'))
    end
  end

  def dripper(chunks, pause)
    lambda do |socket|
      socket.write("HTTP/1.1 200 OK\r\nContent-Length: #{chunks * 10}\r\n\r\n")
      chunks.times do
        sleep pause
        socket.write('0123456789')
      end
    end
  end

  def elapsed
    started = Time.now
    yield
    Time.now - started
  end

  # Ruby >= 2.5 can disable Net::HTTP's silent resend of idempotent requests;
  # earlier Rubies resend once (documented), so the server sees a second connection.
  def expected_connections_after_a_timeout
    Net::HTTP.method_defined?(:max_retries=) ? 1 : 2
  end

  def test_EH_A4_EH_41_read_timeout_raises_timeout_error
    server = start_server { |_request| sleeper(3) }
    client = EasyHttpMaker::Client.new(read_timeout: 0.3)
    took = elapsed do
      error = assert_raises(EasyHttpMaker::TimeoutError) { client.get(server.url('/slow?secret=1')) }
      assert_kind_of Timeout::Error, error.original
      assert_kind_of EasyHttpMaker::ConnectionError, error
    end
    assert_operator took, :<, 2.5
    assert_equal expected_connections_after_a_timeout, server.connections
  end

  def test_EH_A4_EH_43_deadline_caps_a_stalled_server
    server = start_server { |_request| sleeper(5) }
    client = EasyHttpMaker::Client.new(deadline: 0.4)
    took = elapsed { assert_raises(EasyHttpMaker::TimeoutError) { client.get(server.url) } }
    assert_operator took, :<, 1.0
  end

  def test_EH_43_deadline_covers_slowly_trickled_response_headers
    server = start_server do |_request|
      lambda do |socket|
        socket.write("HTTP/1.1 200 OK\r\n")
        40.times do |index|
          sleep 0.2
          socket.write("X-Slow-#{index}: v\r\n")
        end
        socket.write("Content-Length: 0\r\n\r\n")
      end
    end
    client = EasyHttpMaker::Client.new(deadline: 1)
    took = elapsed { assert_raises(EasyHttpMaker::TimeoutError) { client.get(server.url) } }
    assert_operator took, :<, 1.5
  end

  def test_EH_43_deadline_covers_a_stalled_server_within_one_second
    server = start_server { |_request| sleeper(5) }
    took = elapsed { assert_raises(EasyHttpMaker::TimeoutError) { EasyHttpMaker::Client.new(deadline: 1).get(server.url) } }
    assert_operator took, :<, 1.5
  end

  def test_EH_43_deadline_guard_covers_body_streaming
    server = start_server { |_request| dripper(10, 0.15) }
    client = EasyHttpMaker::Client.new(deadline: 0.5)
    error = assert_raises(EasyHttpMaker::TimeoutError) { client.get(server.url) }
    assert_kind_of EasyHttpMaker::ConnectionError, error
  end

  def test_EH_43_deadline_covers_every_redirect_hop
    server = start_server do |request|
      sleep 0.3
      [302, { 'Location' => "/#{request.path.length}x" }, '']
    end
    client = EasyHttpMaker::Client.new(deadline: 0.7, max_redirects: 50)
    assert_raises(EasyHttpMaker::TimeoutError) { client.get(server.url('/a')) }
    assert_operator server.requests.length, :<=, 4
  end

  # 1e-9 s is below the clock resolution, so the budget is already spent when the first hop starts.
  def test_EH_43_spent_deadline_fails_before_any_connection
    server = start_server { |_request| OK_REPLY }
    error = assert_raises(EasyHttpMaker::TimeoutError) { EasyHttpMaker::Client.new(deadline: 1e-9).get(server.url) }
    assert_match(/deadline exceeded/, error.message)
    assert_equal 0, server.connections
  end

  def test_EH_43_generous_deadline_does_not_interfere
    server = start_server { |_request| OK_REPLY }
    assert_equal 200, EasyHttpMaker::Client.new(deadline: 30).get(server.url).status
  end

  def test_EH_A4_oversized_body_is_refused
    server = start_server { |_request| [200, {}, 'x' * 5000] }
    client = EasyHttpMaker::Client.new(max_response_bytes: 1000)
    error = assert_raises(EasyHttpMaker::ResponseTooLarge) { client.get(server.url) }
    assert_match(/1000/, error.message)
  end

  def test_EH_A4_body_exactly_at_the_limit_is_accepted
    server = start_server { |_request| [200, {}, 'x' * 1000] }
    assert_equal 1000, EasyHttpMaker::Client.new(max_response_bytes: 1000).get(server.url).body.bytesize
  end

  def test_EH_A4_chunked_body_without_content_length_is_limited
    server = start_server do |_request|
      lambda do |socket|
        socket.write("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n")
        20.times { socket.write("64\r\n#{'y' * 100}\r\n") }
        socket.write("0\r\n\r\n")
      end
    end
    assert_raises(EasyHttpMaker::ResponseTooLarge) { EasyHttpMaker::Client.new(max_response_bytes: 500).get(server.url) }
    assert_equal 2000, EasyHttpMaker::Client.new.get(server.url).body.bytesize
  end

  def test_EH_A4_nil_limit_means_unlimited
    server = start_server { |_request| [200, {}, 'z' * (11 * 1024 * 1024)] }
    assert_equal 11 * 1024 * 1024, EasyHttpMaker::Client.new(max_response_bytes: nil).get(server.url).body.bytesize
  end

  def test_EH_A4_compressed_bomb_is_limited_after_decompression
    bomb = StringIO.new
    writer = Zlib::GzipWriter.new(bomb)
    writer.write('0' * 2_000_000)
    writer.close
    server = start_server { |_request| [200, { 'Content-Encoding' => 'gzip' }, bomb.string] }
    assert_operator bomb.string.bytesize, :<, 10_000
    assert_raises(EasyHttpMaker::ResponseTooLarge) { EasyHttpMaker::Client.new(max_response_bytes: 100_000).get(server.url) }
  end

  def test_EH_42_a_replayed_response_never_doubles_the_body
    served = 0
    server = start_server do |_request|
      served += 1
      first = served == 1
      lambda do |socket|
        socket.write("HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\n01234")
        socket.write('56789') unless first
      end
    end
    if Net::HTTP.method_defined?(:max_retries=)
      error = assert_raises(EasyHttpMaker::ConnectionError) { EasyHttpMaker::Client.new.get(server.url) }
      assert_kind_of EOFError, error.original
      assert_equal 1, server.connections
    else
      assert_equal '0123456789', EasyHttpMaker::Client.new.get(server.url).body
      assert_equal 2, server.connections
    end
  end

  def test_EH_45_short_body_with_an_undecoded_content_encoding_is_rejected
    %w[identity br].each do |encoding|
      server = start_server do |_request|
        ->(socket) { socket.write("HTTP/1.1 200 OK\r\nContent-Encoding: #{encoding}\r\nContent-Length: 50\r\n\r\nshort") }
      end
      error = assert_raises(EasyHttpMaker::ConnectionError, encoding) { EasyHttpMaker::Client.new.get(server.url) }
      assert_kind_of EOFError, error.original
    end
  end

  def client_sockets_open_to(port)
    ObjectSpace.each_object(BasicSocket).select do |socket|
      begin
        !socket.closed? && socket.peeraddr[1] == port
      rescue SystemCallError, IOError
        false
      end
    end
  end

  # A server that accepts TCP but never answers the TLS handshake.
  def silent_tls_peer
    listener = TCPServer.new('127.0.0.1', 0)
    accepted = []
    acceptor = Thread.new { loop { accepted << listener.accept } }
    [listener, accepted, acceptor]
  end

  def test_EH_43_deadline_expiring_during_the_tls_handshake_leaks_no_socket
    listener, accepted, acceptor = silent_tls_peer
    port = listener.addr[1]
    client = EasyHttpMaker::Client.new(deadline: 0.15, ca_file: Tls.ca_file)
    assert_empty client_sockets_open_to(port)
    GC.disable
    begin
      errors = Array.new(10) do
        assert_raises(EasyHttpMaker::TimeoutError) { client.get("https://127.0.0.1:#{port}/") }
      end
      assert_empty client_sockets_open_to(port), 'client sockets were left open'
      errors.each do |error|
        assert_equal 'deadline exceeded', error.message
        assert_nil error.original
        assert_nil error.cause if error.respond_to?(:cause)
      end
    ensure
      GC.enable
      acceptor.kill
      accepted.each(&:close)
      listener.close
    end
  end

  def test_EH_10_transport_is_frozen
    assert EasyHttpMaker::Client.new.instance_variable_get(:@transport).frozen?
  end

  # A listener whose accept queue is full: further connection attempts hang.
  def blackhole_listener
    listener = Socket.new(Socket::AF_INET, Socket::SOCK_STREAM, 0)
    listener.bind(Socket.sockaddr_in(0, '127.0.0.1'))
    listener.listen(0)
    port = listener.local_address.ip_port
    fillers = Array.new(4) do
      filler = Socket.new(Socket::AF_INET, Socket::SOCK_STREAM, 0)
      begin
        filler.connect_nonblock(Socket.sockaddr_in(port, '127.0.0.1'))
      rescue IO::WaitWritable, SystemCallError
        nil
      end
      filler
    end
    [listener, fillers, port]
  end

  # Two expiring timers on one thread would leak a second exception into the
  # caller after the call returned (Net::HTTP times the connect out itself
  # before Ruby 4.0).
  def test_EH_43_deadline_during_connect_leaves_no_stray_exception
    listener, fillers, port = blackhole_listener
    client = EasyHttpMaker::Client.new(deadline: 0.05)
    strays = []
    60.times do
      assert_raises(EasyHttpMaker::TimeoutError) { client.get("http://127.0.0.1:#{port}/") }
      begin
        sleep 0.01
      rescue Exception => e # rubocop:disable Lint/RescueException
        strays << e.class
      end
    end
    assert_empty strays
  ensure
    fillers.each(&:close) if fillers
    listener.close if listener
  end

  def test_EH_43_short_read_timeout_wins_over_a_long_deadline
    server = start_server { |_request| sleeper(5) }
    client = EasyHttpMaker::Client.new(read_timeout: 0.2, deadline: 5)
    took = elapsed do
      error = assert_raises(EasyHttpMaker::TimeoutError) { client.get(server.url) }
      assert_kind_of Net::ReadTimeout, error.original
    end
    assert_operator took, :<, 1.5
    assert_operator took, :>=, 0.15
  end

  # Pins both sides of the capability: with max_retries= the open timeout is
  # kept (margin rule); without it (Ruby < 2.5) only the deadline bounds connects.
  def test_EH_43_open_timeout_under_a_deadline_follows_the_resend_capability
    listener, fillers, port = blackhole_listener
    client = EasyHttpMaker::Client.new(open_timeout: 0.2, deadline: 1.0)
    took = nil
    error = nil
    took = elapsed { error = assert_raises(EasyHttpMaker::TimeoutError) { client.get("http://127.0.0.1:#{port}/") } }
    if Net::HTTP.method_defined?(:max_retries=)
      assert_kind_of Net::OpenTimeout, error.original
      assert_operator took, :<, 0.7
    else
      assert_equal 'deadline exceeded', error.message
      assert_nil error.original
      assert_operator took, :>=, 0.9
      assert_operator took, :<, 1.6
    end
  ensure
    fillers.each(&:close) if fillers
    listener.close if listener
  end
end
