# frozen_string_literal: true

require 'socket'

# A local proxy that refuses every CONNECT with the given status (407 or 502),
# to exercise the error Net::HTTP raises when a proxy tunnel cannot be built.
class ConnectProxy
  REASONS = { 407 => 'Proxy Authentication Required', 502 => 'Bad Gateway' }.freeze

  attr_reader :port, :requests

  def initialize(status)
    @status = status
    @requests = []
    @mutex = Mutex.new
  end

  def start
    @listener = TCPServer.new('127.0.0.1', 0)
    @port = @listener.addr[1]
    @acceptor = Thread.new { accept_loop }
    self
  end

  def stop
    @acceptor.kill
    @acceptor.join
    @listener.close
    nil
  end

  def url
    "http://127.0.0.1:#{port}"
  end

  def recorded
    @mutex.synchronize { @requests.dup }
  end

  private

  def accept_loop
    loop do
      socket = @listener.accept
      Thread.new(socket) { |client| refuse(client) }
    end
  rescue IOError, SystemCallError
    nil
  end

  def refuse(socket)
    line = socket.gets("\r\n")
    nil while (header = socket.gets("\r\n")) && header != "\r\n"
    @mutex.synchronize { @requests << line.to_s.chomp }
    socket.write("HTTP/1.1 #{@status} #{REASONS.fetch(@status)}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
  rescue IOError, SystemCallError
    nil
  ensure
    socket.close unless socket.closed?
  end
end
