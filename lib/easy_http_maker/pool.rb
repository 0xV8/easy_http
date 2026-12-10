# frozen_string_literal: true

require 'net/http'

module EasyHttpMaker
  # Idle keep-alive connections per origin (EH-47). Internal.
  #
  # The Mutex only guards the tables below; connections are closed outside it, so
  # it is never held during network I/O. Idle entries are kept in check-in order
  # (an insertion-ordered Hash, O(1) to delete from), also per origin, so expired
  # ones are taken from the front and a take or give-back costs the same however
  # many origins are idle. Time.now is not monotonic: a backward jump can only
  # delay a close. After a fork the child sees another process id and starts with
  # empty tables, so it never uses, closes or shuts down the parent's connections.
  class Pool
    MAX_IDLE = 4

    # Net::HTTP's keep_alive_timeout: an idle connection is reused only within it.
    IDLE_TIMEOUT = 2

    def self.discard(http)
      http.finish if http.started?
      nil
    end

    def initialize
      @mutex = Mutex.new
      forget
    end

    # The connections hold no header values; only their number is shown.
    def inspect
      "#<#{self.class} idle=#{@mutex.synchronize { @order.length }}>"
    end

    # An idle started connection for +origin+, or nil. Expired idle connections
    # of every origin are closed on the way.
    def checkout(origin)
      expired = []
      http = @mutex.synchronize { take(origin, expired) }
      expired.each { |stale| self.class.discard(stale) }
      http
    end

    # Keeps +http+ idle, or closes it when the origin already holds MAX_IDLE.
    # Expired idle connections of every origin are closed on the way.
    def checkin(origin, http)
      expired = []
      overflow = @mutex.synchronize { put(origin, http, expired) }
      (expired + [overflow]).reject(&:nil?).each { |stale| self.class.discard(stale) }
      nil
    end

    def close
      entries = @mutex.synchronize do
        @pid == Process.pid || forget # a forked child holds nothing of its own yet
        all = @order.values.map { |entry| entry[1] }
        forget
        all
      end
      entries.each { |http| self.class.discard(http) }
      nil
    end

    private

    # Empty tables for this process: +order+ maps a sequence number to
    # [origin, connection, time]; +origins+ maps an origin to its sequence numbers.
    def forget
      @pid = Process.pid
      @order = {}
      @origins = {}
      @sequence = 0
    end

    def take(origin, expired)
      sweep(expired)
      list = @origins[origin]
      return nil unless list
      id = list.pop
      drop_if_empty(origin)
      @order.delete(id)[1]
    end

    def put(origin, http, expired)
      sweep(expired)
      list = (@origins[origin] ||= [])
      return http if list.length >= MAX_IDLE
      @sequence += 1
      list << @sequence
      @order[@sequence] = [origin, http, Time.now.to_f]
      nil
    end

    def drop_if_empty(origin)
      @origins.delete(origin) if @origins[origin].empty?
    end

    # Moves every expired entry, oldest first, into +expired+; stops at the first
    # live one. Another process id means we are a forked child: drop the tables.
    def sweep(expired)
      @pid == Process.pid || forget
      limit = Time.now.to_f - IDLE_TIMEOUT
      while (oldest = @order.first) && oldest[1][2] < limit
        id, (origin, http, _) = oldest
        @order.delete(id)
        list = @origins[origin]
        list.shift
        drop_if_empty(origin)
        expired << http
      end
    end
  end

  private_constant :Pool
end
