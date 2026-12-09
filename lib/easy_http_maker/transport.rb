# frozen_string_literal: true

require 'net/http'
require 'openssl'
require 'timeout'
require 'zlib'
require_relative 'budget'
require_relative 'errors'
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
      Net::HTTPHeaderSyntaxError, Zlib::Error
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

    def initialize(timeouts, max_response_bytes, ca_file, ca_path)
      @timeouts = timeouts
      @max_response_bytes = max_response_bytes
      @ca_file = ca_file
      @ca_path = ca_path
      freeze
    end

    # Wrapping errors are raised here, outside the rescue block in #attempt, so
    # that they carry no cause.
    def exchange(verb, uri, headers, payload, budget)
      remaining = budget.remaining
      response, failure = attempt(verb, uri, headers, payload, budget, remaining)
      raise wrap(failure, verb, uri) if failure
      response
    end

    private

    def attempt(verb, uri, headers, payload, budget, remaining)
      http = connection(uri, budget, remaining)
      request = build_request(verb, uri, headers, payload)
      body = nil
      raw = budget.guard(remaining) { http.request(request) { |response| body = read_body(request, response) } }
      [Response.new(raw, uri.to_s, body), nil]
    rescue Timeout::Error, DeadlineExpired, *CONNECTION_ERRORS => e
      [nil, e]
    end

    def wrap(failure, verb, uri)
      return TimeoutError.new('deadline exceeded') if failure.is_a?(DeadlineExpired)
      klass = failure.is_a?(Timeout::Error) ? TimeoutError : ConnectionError
      klass.new("#{verb} #{Response.display_url(uri)} failed: #{failure.class}: #{failure.message}", failure)
    end

    def connection(uri, budget, remaining)
      http = Net::HTTP.new(uri.hostname, uri.port)
      http.use_ssl = Target.https?(uri)
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      http.ca_file = @ca_file if @ca_file
      http.ca_path = @ca_path if @ca_path
      values = {
        'open_timeout' => budget.cap(@timeouts[:open], remaining, OPEN_MARGIN), 'read_timeout' => budget.cap(@timeouts[:read], remaining),
        'write_timeout' => budget.cap(@timeouts[:write], remaining), 'max_retries' => 0
      }
      SETTERS.each { |name| http.public_send("#{name}=", values.fetch(name)) }
      http
    end

    def build_request(verb, uri, headers, payload)
      request = REQUEST_CLASSES.fetch(verb).new(uri.request_uri, headers)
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
