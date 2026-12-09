# frozen_string_literal: true

require 'json'
require 'uri'
require_relative 'budget'
require_relative 'errors'
require_relative 'headers'
require_relative 'response'
require_relative 'target'
require_relative 'transport'
require_relative 'version'

module EasyHttpMaker
  # Configurable, immutable and thread-safe HTTP client.
  class Client
    DEFAULT_MAX_RESPONSE_BYTES = 10 * 1024 * 1024
    VERBS = Transport::REQUEST_CLASSES.keys.freeze
    REDIRECT_STATUSES = [301, 302, 303, 307, 308].freeze
    KEEP_METHOD_STATUSES = [307, 308].freeze
    CROSS_ORIGIN_HEADERS = %w[Authorization Cookie Proxy-Authorization Host].freeze
    BODY_HEADERS = %w[Content-Type Content-Length].freeze
    private_constant :REDIRECT_STATUSES, :KEEP_METHOD_STATUSES, :CROSS_ORIGIN_HEADERS, :BODY_HEADERS

    def initialize(open_timeout: 10, read_timeout: 30, write_timeout: 30, deadline: nil, max_redirects: 5,
                   max_response_bytes: DEFAULT_MAX_RESPONSE_BYTES, headers: {}, ca_file: nil, ca_path: nil)
      @timeouts = {
        open: positive_number!(:open_timeout, open_timeout),
        read: positive_number!(:read_timeout, read_timeout),
        write: positive_number!(:write_timeout, write_timeout)
      }.freeze
      @deadline = deadline.nil? ? nil : positive_number!(:deadline, deadline)
      @max_redirects = integer_at_least!(:max_redirects, max_redirects, 0)
      @max_response_bytes = max_response_bytes.nil? ? nil : integer_at_least!(:max_response_bytes, max_response_bytes, 1)
      @headers = Headers.merge({ 'User-Agent' => "easy_http_maker/#{VERSION}" }, Headers.normalize(headers)).freeze
      @transport = Transport.new(@timeouts, @max_response_bytes, optional_path(ca_file), optional_path(ca_path))
      freeze
    end

    def get(url, query: nil, headers: {})
      request('GET', url, query: query, headers: headers)
    end

    def head(url, query: nil, headers: {})
      request('HEAD', url, query: query, headers: headers)
    end

    def delete(url, query: nil, headers: {})
      request('DELETE', url, query: query, headers: headers)
    end

    def options(url, query: nil, headers: {})
      request('OPTIONS', url, query: query, headers: headers)
    end

    def post(url, query: nil, headers: {}, json: nil, form: nil, body: nil)
      request('POST', url, query: query, headers: headers, json: json, form: form, body: body)
    end

    def put(url, query: nil, headers: {}, json: nil, form: nil, body: nil)
      request('PUT', url, query: query, headers: headers, json: json, form: form, body: body)
    end

    def patch(url, query: nil, headers: {}, json: nil, form: nil, body: nil)
      request('PATCH', url, query: query, headers: headers, json: json, form: form, body: body)
    end

    def request(method, url, query: nil, headers: {}, json: nil, form: nil, body: nil)
      verb = normalize_verb(method)
      uri = Target.with_query(Target.parse(url, InvalidURLError), query)
      payload, content_type = build_payload(json, form, body)
      merged = Headers.merge(@headers, Headers.normalize(headers))
      merged = Headers.merge({ 'Content-Type' => content_type }, merged) if content_type
      follow(verb, uri, merged, payload, Budget.new(@deadline))
    end

    # Header values are never shown.
    def inspect
      "#<#{self.class} open_timeout=#{@timeouts[:open]} read_timeout=#{@timeouts[:read]} " \
        "write_timeout=#{@timeouts[:write]} deadline=#{@deadline.inspect} max_redirects=#{@max_redirects} " \
        "max_response_bytes=#{@max_response_bytes.inspect} headers=[#{@headers.keys.join(', ')}]>"
    end

    private

    def positive_number!(name, value)
      return value if value.is_a?(Numeric) && value.real? && value.to_f.finite? && value > 0
      raise ArgumentError, "#{name} must be a positive number"
    end

    def integer_at_least!(name, value, minimum)
      return value if value.is_a?(Integer) && value >= minimum
      raise ArgumentError, "#{name} must be an Integer >= #{minimum}"
    end

    def optional_path(path)
      path.nil? ? nil : path.to_s
    end

    def normalize_verb(method)
      verb = method.to_s.upcase
      raise ArgumentError, "unsupported HTTP method: #{method.to_s.inspect}" unless VERBS.include?(verb)
      verb
    end

    # Returns [payload, default content type].
    def build_payload(json, form, body)
      given = [json, form, body].count { |value| !value.nil? }
      raise ArgumentError, 'pass at most one of json, form and body' if given > 1
      return [nil, nil] if given.zero?
      return [JSON.generate(json, quirks_mode: true), 'application/json'] unless json.nil?
      return [URI.encode_www_form(checked_form(form)), 'application/x-www-form-urlencoded'] unless form.nil?
      raise ArgumentError, 'body must be a String' unless body.is_a?(String)
      [body, 'application/octet-stream']
    end

    def checked_form(form)
      return form if form.is_a?(Hash) || form.is_a?(Array)
      raise ArgumentError, 'form must be a Hash or an Array of pairs'
    end

    def follow(verb, uri, headers, payload, budget)
      hops = 0
      loop do
        response = @transport.exchange(verb, uri, headers, payload, budget)
        return response unless follow?(response)
        if hops >= @max_redirects
          raise TooManyRedirects, "stopped after #{@max_redirects} redirects at #{Response.display_url(uri)}"
        end
        target = redirect_target(uri, response.header('location'))
        headers = Headers.without(headers, CROSS_ORIGIN_HEADERS) unless Target.same_origin?(uri, target)
        next_verb = redirect_verb(response.status, verb)
        if next_verb != verb
          payload = nil
          headers = Headers.without(headers, BODY_HEADERS)
        end
        verb = next_verb
        uri = target
        hops += 1
      end
    end

    # A blank Location counts as absent.
    def follow?(response)
      @max_redirects > 0 && REDIRECT_STATUSES.include?(response.status) && !response.header('location').to_s.strip.empty?
    end

    def redirect_target(current, location)
      target = Target.parse(resolve_location(current, location.strip), RedirectError)
      if Target.https?(current) && !Target.https?(target)
        raise RedirectError, 'refusing to follow an https to http redirect'
      end
      target
    end

    # The RedirectError is raised outside the rescue block (no cause).
    def resolve_location(current, location)
      joined, failure = attempt_join(current, location)
      raise RedirectError.new('invalid redirect location', failure) if failure
      joined
    end

    def attempt_join(current, location)
      [URI.join(current.to_s, location), nil]
    rescue URI::Error => e
      [nil, e]
    end

    def redirect_verb(status, verb)
      return verb if KEEP_METHOD_STATUSES.include?(status) || verb == 'HEAD'
      status == 303 || verb == 'POST' ? 'GET' : verb
    end
  end
end
