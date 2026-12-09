# frozen_string_literal: true

require 'net/http'
require 'openssl'
require 'timeout'
require 'zlib'
require_relative 'budget'
require_relative 'errors'
require_relative 'pool'
require_relative 'response'
require_relative 'target'

module EasyHttpMaker
  # One HTTP exchange over a fresh connection, without redirect handling
  # (EH-40 ... EH-45). Internal.
  class Transport
    REQUEST_CLASSES = {
      'GET' => Net::HTTP::Get, 'HEAD' => Net::HTTP::Head, 'POST' => Net::HTTP::Post,
      'PUT' => Net::HTTP::Put, 'PATCH' => Net::HTTP::Patch, 'DELETE' => Net::HTTP::Delete,
      'OPTIONS' => Net::HTTP::Options
    }.freeze

    CONNECTION_ERRORS = [
      SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse,
      Net::HTTPHeaderSyntaxError, Zlib::Error, Net::ProtocolError
    ].freeze

    # Content codings Net::HTTP decodes itself (and then removes the header).
    DECODED_ENCODINGS = %w[gzip x-gzip deflate].freeze

    # Compatibility point: without max_retries= (Ruby < 2.5) Net::HTTP resends an
    # idempotent request after a read timeout and reconnects mid-hop under its own
    # open timer, which could expire together with the deadline guard. There the
    # open timeout is never set under a deadline (an infinite margin), and the
    # guard alone bounds connects.
    OPEN_MARGIN = (Net::HTTP.method_defined?(:max_retries=) && Budget::MARGIN) || Float::INFINITY

    # Compatibility point: write_timeout= exists on Ruby >= 2.6 and max_retries=
    # on >= 2.5; whatever this Ruby lacks is simply not applied.
    SETTERS = %w[open_timeout read_timeout write_timeout max_retries].select do |name|
      Net::HTTP.method_defined?("#{name}=")
    end.freeze

    # Errors that mean "the server closed an idle connection".
    # OpenSSL 3 raises SSLError when the server drops an idle TLS connection
    # without close_notify.
    STALE_ERRORS = [EOFError, Errno::ECONNRESET, Errno::EPIPE, Errno::ECONNABORTED, OpenSSL::SSL::SSLError].freeze
    IDEMPOTENT_VERBS = %w[GET HEAD PUT DELETE OPTIONS].freeze

    # Compatibility point: where max_retries= exists Net::HTTP is told not to
    # retry, so a stale pooled connection is retried here once. Without it
    # (Ruby < 2.5) Net::HTTP already retries idempotent requests itself and a
    # second retry would be wrong.
    RETRY_STALE = Net::HTTP.method_defined?(:max_retries=)

    def initialize(timeouts, max_response_bytes, cert_store, policy, pool)
      @timeouts = timeouts
      @max_response_bytes = max_response_bytes
      @cert_store = cert_store
      @policy = policy
      @pool = pool
      @setters = SETTERS.reject { |name| name == 'max_retries' && !policy.limit_retries? }.freeze
      freeze
    end

    # Wrapping errors are raised here, outside the rescue block in #attempt, so
    # that they carry no cause.
    def exchange(verb, uri, headers, payload, budget)
      remaining = budget.remaining
      response, failure = if @pool
                            attempt_pooled(verb, uri, headers, payload, budget, remaining)
                          else
                            attempt(verb, uri, headers, payload, budget, remaining)
                          end
      raise wrap(failure, verb, uri) if failure
      response
    end

    # Nothing the transport holds (CA store, timeouts, pool) can show a secret.
    def inspect
      "#<#{self.class} keep_alive=#{!@pool.nil?}>"
    end

    # Closes idle pooled connections (none without keep-alive).
    def close
      @pool && @pool.close
      nil
    end

    private

    def attempt(verb, uri, headers, payload, budget, remaining)
      http = build_http(uri)
      apply_timeouts(http, budget, remaining)
      request = build_request(verb, uri, headers, payload)
      body = nil
      raw = budget.guard(remaining) { http.request(request) { |response| body = read_body(request, response) } }
      [Response.new(raw, uri.to_s, body), nil]
    rescue Timeout::Error, DeadlineExpired, *CONNECTION_ERRORS => e
      [nil, e]
    end

    # A pooled exchange; a stale reused connection is retried once on a new one,
    # within the deadline (the budget is read again).
    def attempt_pooled(verb, uri, headers, payload, budget, remaining)
      response, failure, stale = pooled_once(verb, uri, headers, payload, budget, remaining, true)
      return [response, failure] unless stale
      response, failure, = pooled_once(verb, uri, headers, payload, budget, budget.remaining, false)
      [response, failure]
    end

    # Returns [response, failure, retry on a new connection?]. The connection goes
    # back to the pool only after a complete, reusable response; in every other
    # case (error, timeout, deadline, size limit, Connection: close) it is closed.
    def pooled_once(verb, uri, headers, payload, budget, remaining, reuse)
      origin = Target.origin(uri)
      http = reuse ? @pool.checkout(origin) : nil
      reused = !http.nil?
      http ||= build_http(uri)
      apply_timeouts(http, budget, remaining)
      request = build_request(verb, uri, headers, payload)
      seen = false
      body = nil
      keep = false
      begin
        raw = budget.guard(remaining) do
          http.start unless http.started?
          http.request(request) do |response|
            seen = true
            body = read_body(request, response)
          end
        end
        response = Response.new(raw, uri.to_s, body)
        keep = reusable?(response) && !close_requested?(request)
        [response, nil, false]
      rescue Timeout::Error, DeadlineExpired, *CONNECTION_ERRORS => e
        [nil, e, reused && !seen && stale?(verb, e)]
      ensure
        keep ? @pool.checkin(origin, http) : Pool.discard(http)
      end
    end

    def stale?(verb, failure)
      RETRY_STALE && IDEMPOTENT_VERBS.include?(verb) && STALE_ERRORS.any? { |klass| failure.is_a?(klass) }
    end

    # Net::HTTP closes the socket itself after Connection: close or an HTTP/1.0
    # response without keep-alive; such a connection is not kept.
    def reusable?(response)
      given = tokens(response.header('connection'))
      !given.include?('close') && (response.raw.http_version != '1.0' || given.include?('keep-alive'))
    end

    # The request itself asked for the connection to be closed.
    def close_requested?(request)
      %w[connection proxy-connection].any? { |name| tokens(request[name]).include?('close') }
    end

    def tokens(value)
      value.to_s.downcase.split(/\s*,\s*/)
    end

    def wrap(failure, verb, uri)
      return TimeoutError.new('deadline exceeded') if failure.is_a?(DeadlineExpired)
      klass = failure.is_a?(Timeout::Error) ? TimeoutError : ConnectionError
      klass.new("#{verb} #{Response.display_url(uri)} failed: #{failure.class}#{detail(failure)}", failure)
    end

    # ": message", unless it is empty or only repeats the class name
    # (Net::ReadTimeout's message is the class plus a socket inspect).
    def detail(failure)
      message = failure.message.to_s
      message.empty? || message.start_with?(failure.class.name) ? '' : ": #{message}"
    end

    def build_http(uri)
      http = Net::HTTP.new(uri.hostname, uri.port, *@policy.proxy_args)
      http.use_ssl = Target.https?(uri)
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      http.cert_store = @cert_store if @cert_store
      http
    end

    def apply_timeouts(http, budget, remaining)
      values = {
        'open_timeout' => budget.cap(@timeouts[:open], remaining, OPEN_MARGIN),
        'read_timeout' => budget.cap(@timeouts[:read], remaining),
        'write_timeout' => budget.cap(@timeouts[:write], remaining), 'max_retries' => 0
      }
      @setters.each { |name| http.public_send("#{name}=", values.fetch(name)) }
    end

    def build_request(verb, uri, headers, payload)
      request = @policy.request_class(verb).new(uri.request_uri, headers)
      request.body = payload if payload
      request
    end

    # Net::HTTP re-invokes the response block when it retries an idempotent
    # request (Ruby 2.0-2.4 cannot disable that), so all state is per call.
    def read_body(request, response)
      buffer = String.new
      encoded = response['content-encoding']
      response.read_body do |chunk|
        buffer << chunk
        if @max_response_bytes && buffer.bytesize > @max_response_bytes
          raise ResponseTooLarge, "response body exceeds #{@max_response_bytes} bytes"
        end
      end
      response.body = buffer
      decoded = DECODED_ENCODINGS.include?(encoded.to_s.downcase) && response['content-encoding'].nil?
      raise EOFError, 'response body ended before Content-Length bytes' if truncated?(request, response, buffer, decoded)
      buffer
    end

    # Net::HTTP silently accepts a connection that closes before Content-Length
    # bytes arrived. A body Net::HTTP decoded (gzip or deflate; it then drops
    # Content-Encoding) no longer has the declared length and is not checked.
    def truncated?(request, response, buffer, decoded)
      declared = response['content-length']
      declared && !decoded && request.response_body_permitted? && response.class.body_permitted? &&
        buffer.bytesize < declared.to_i
    end
  end

  private_constant :Transport
end
