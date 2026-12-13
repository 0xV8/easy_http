# frozen_string_literal: true

require 'socket'
require 'openssl'
require_relative 'tls'

# In-process HTTP/1.1 server on 127.0.0.1 (optionally TLS) for tests.
#
# The handler block receives a TestServer::Request and returns either
# [status, headers, body] (headers values may be Arrays for repeated fields)
# or a callable that receives the socket and writes the response itself, which
# is how slow, truncated and malformed responses are produced; a callable that
# returns :keep_alive leaves the connection open for the next request.
class TestServer
  Request = Struct.new(:method, :target, :path, :query, :headers, :body)

  REASONS = {
    200 => 'OK', 204 => 'No Content', 301 => 'Moved Permanently', 302 => 'Found', 303 => 'See Other',
    304 => 'Not Modified', 307 => 'Temporary Redirect', 308 => 'Permanent Redirect', 400 => 'Bad Request',
    404 => 'Not Found', 500 => 'Internal Server Error'
  }.freeze

  attr_reader :port

  # options: :tls => Tls::Identity serves https with that certificate.
  def initialize(options = {}, &handler)
    @identity = options[:tls]
    @handler = handler
    @requests = []
    @connections = 0
    @closed = 0
    @mutex = Mutex.new
    @sockets = []
    @threads = []
    @stopping = false
  end

  def self.response(status, headers, body, head_only = false)
    lines = ["HTTP/1.1 #{status} #{REASONS.fetch(status, 'Status')}"]
    headers.each do |name, values|
      Array(values).each { |value| lines << "#{name}: #{value}" }
    end
    lines << "Content-Length: #{body.bytesize}" unless headers.keys.any? { |k| k.downcase == 'content-length' }
    head = lines.join("\r\n") + "\r\n\r\n"
    head_only || [204, 304].include?(status) ? head : head + body
  end

  def start
    tcp = TCPServer.new('127.0.0.1', 0)
    @port = tcp.addr[1]
    @tcp = tcp
    @listener = tcp
    if @identity
      @listener = OpenSSL::SSL::SSLServer.new(tcp, Tls.server_context(@identity))
      @listener.start_immediately = false
    end
    @acceptor = Thread.new { accept_loop }
    self
  end

  # Stops accepting, wakes every connection thread and joins them all. SSL objects are never closed from a
  # thread other than the one using them (old Rubies crash in OpenSSL when two threads share one): only the
  # underlying TCP sockets are shut down, and each connection thread closes its own socket on the way out.
  def stop
    @stopping = true
    wake_acceptor
    close_quietly(@tcp)
    join_or_kill(@acceptor)
    sockets, threads = @mutex.synchronize { [@sockets.dup, @threads.dup] }
    sockets.each { |socket| interrupt(socket) }
    threads.each { |thread| join_or_kill(thread) }
    nil
  end

  def scheme
    @identity ? 'https' : 'http'
  end

  def url(path = '/')
    "#{scheme}://127.0.0.1:#{port}#{path}"
  end

  def requests
    @mutex.synchronize { @requests.dup }
  end

  def connections
    @mutex.synchronize { @connections }
  end

  # Connections whose service ended: the client closed them (or they failed).
  def closed_connections
    @mutex.synchronize { @closed }
  end

  # Waits (up to +seconds+) until +count+ connections have been closed; returns
  # whether they were. Waiting for an event, not measuring time.
  def wait_closed(count, seconds = 5)
    limit = Time.now + seconds
    sleep 0.01 while closed_connections < count && Time.now < limit
    closed_connections >= count
  end

  private

  # Closing a listening socket does not wake a thread blocked in accept on every Ruby; a connection does.
  def wake_acceptor
    TCPSocket.new('127.0.0.1', @port).close
  rescue IOError, SystemCallError
    nil
  end

  # Accepts plain TCP only: the TLS handshake happens in the connection thread (start_immediately is false).
  def accept_loop
    until @stopping
      socket = begin
        @listener.accept
      rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
        break
      end
      if @stopping
        close_quietly(socket)
        break
      end
      @mutex.synchronize do
        @connections += 1
        @sockets << socket
        @threads << Thread.new(socket) { |client| serve(client) }
      end
    end
  end

  def serve(socket)
    socket = socket.accept if socket.respond_to?(:accept) # TLS handshake
    loop do
      request = read_request(socket)
      break unless request
      @mutex.synchronize { @requests << request }
      break unless respond(socket, request)
    end
  rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
    nil
  ensure
    close_quietly(socket)
    @mutex.synchronize { @closed += 1 }
  end

  # Returns false when the connection should be closed.
  def respond(socket, request)
    result = @handler.call(request)
    if result.respond_to?(:call)
      return result.call(socket) == :keep_alive
    end
    status, headers, body = result
    socket.write(self.class.response(status, headers, body, request.method == 'HEAD'))
    request.headers['connection'].to_s.downcase != 'close'
  end

  def read_request(socket)
    line = socket.gets("\r\n")
    return nil unless line
    method, target = line.split(' ')
    headers = {}
    while (header = socket.gets("\r\n")) && header != "\r\n"
      name, value = header.b.chomp.split(':', 2)
      headers[name.downcase] = value.to_s.strip
    end
    body = socket.read(headers['content-length'].to_i).to_s
    path, query = target.split('?', 2)
    Request.new(method, target, path, query, headers, body)
  end

  def join_or_kill(thread)
    thread.kill if thread && !thread.join(5)
  end

  # Wakes the thread blocked on this connection without touching the SSL object itself.
  def interrupt(socket)
    (socket.respond_to?(:to_io) ? socket.to_io : socket).shutdown
  rescue IOError, SystemCallError
    nil
  end

  def close_quietly(socket)
    socket.close
  rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
    nil
  end
end
