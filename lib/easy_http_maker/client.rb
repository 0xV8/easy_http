# frozen_string_literal: true

require 'json'
require 'openssl'
require 'uri'
require_relative 'budget'
require_relative 'errors'
require_relative 'headers'
require_relative 'json_body'
require_relative 'policy'
require_relative 'pool'
require_relative 'response'
require_relative 'target'
require_relative 'transport'
require_relative 'version'

module EasyHttpMaker
  # Configurable, immutable and thread-safe HTTP client.
  class Client
    DEFAULT_MAX_RESPONSE_BYTES = 10 * 1024 * 1024
    CROSS_ORIGIN_HEADERS = %w[Authorization Cookie Proxy-Authorization Host].freeze
    BODY_HEADERS = %w[Content-Type Content-Length].freeze
    private_constant :CROSS_ORIGIN_HEADERS, :BODY_HEADERS

    # The client of the EASY_HTTP facade: the same class with another policy.
    def self.build(policy, settings)
      client = allocate
      client.send(:configure, policy, settings)
      client
    end
    private_class_method :build

    # Does nothing but #configure, which Client.build also runs.
    def initialize(open_timeout: 10, read_timeout: 30, write_timeout: 30, deadline: nil, max_redirects: 5,
                   max_response_bytes: DEFAULT_MAX_RESPONSE_BYTES, headers: {}, ca_file: nil, ca_path: nil,
                   keep_alive: false)
      configure(Policy.new, open_timeout: open_timeout, read_timeout: read_timeout, write_timeout: write_timeout,
                            deadline: deadline, max_redirects: max_redirects, max_response_bytes: max_response_bytes,
                            headers: headers, ca_file: ca_file, ca_path: ca_path, keep_alive: keep_alive)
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

    # Closes the idle keep-alive connections (EH-47). The client stays usable.
    def close
      @transport.close
    end

    # Header values are never shown.
    def inspect
      "#<#{self.class} open_timeout=#{@timeouts[:open]} read_timeout=#{@timeouts[:read]} " \
        "write_timeout=#{@timeouts[:write]} deadline=#{@deadline.inspect} max_redirects=#{@max_redirects} " \
        "max_response_bytes=#{@max_response_bytes.inspect} keep_alive=#{@keep_alive} " \
        "headers=[#{@headers.keys.join(', ')}]>"
    end

    private

    # Shared by #initialize and the internal client of the EASY_HTTP facade,
    # which passes its own policy; +settings+ holds the options of #initialize.
    def configure(policy, settings)
      @policy = policy
      @timeouts = {
        open: positive_number!(:open_timeout, settings[:open_timeout]),
        read: positive_number!(:read_timeout, settings[:read_timeout]),
        write: positive_number!(:write_timeout, settings[:write_timeout])
      }.freeze
      @deadline = settings[:deadline].nil? ? nil : positive_number!(:deadline, settings[:deadline])
      @max_redirects = integer_at_least!(:max_redirects, settings[:max_redirects], 0)
      limit = settings[:max_response_bytes]
      @max_response_bytes = limit.nil? ? nil : integer_at_least!(:max_response_bytes, limit, 1)
      @headers = Headers.merge(policy.default_headers, Headers.normalize(settings[:headers])).freeze
      @keep_alive = settings[:keep_alive]
      raise ArgumentError, 'keep_alive must be true or false' unless [true, false].include?(@keep_alive)
      store = build_store(settings[:ca_file], settings[:ca_path])
      @transport = Transport.new(@timeouts, @max_response_bytes, store, policy, @keep_alive ? Pool.new : nil)
      freeze
    end

    # One CA store for every connection instead of reading the files per
    # connection (EH-46). The raise happens outside the rescue (no cause).
    def build_store(ca_file, ca_path)
      return nil if ca_file.nil? && ca_path.nil?
      store = OpenSSL::X509::Store.new
      failure = load_authorities(store, optional_path(ca_file), optional_path(ca_path))
      raise ArgumentError, 'ca_file or ca_path is not readable' if failure
      store
    end

    # Returns a failure description, or nil when everything loaded.
    def load_authorities(store, ca_file, ca_path)
      return 'ca_file' if ca_file && !File.file?(ca_file)
      return 'ca_path' if ca_path && !(File.directory?(ca_path) && File.executable?(ca_path))
      Dir.entries(ca_path) if ca_path # EACCES when the directory cannot be listed
      store.add_file(ca_file) if ca_file
      store.add_path(ca_path) if ca_path
      nil
    rescue OpenSSL::X509::StoreError, SystemCallError => e
      e.class.name
    end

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
      raise ArgumentError, "unsupported HTTP method: #{method.to_s.inspect}" unless @policy.verbs.include?(verb)
      verb
    end

    # Returns [payload, default content type].
    def build_payload(json, form, body)
      given = [json, form, body].count { |value| !value.nil? }
      raise ArgumentError, 'pass at most one of json, form and body' if given > 1
      return [nil, nil] if given.zero?
      return [JsonBody.generate(json), 'application/json'] unless json.nil?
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
      @max_redirects > 0 && redirect?(response)
    end

    # A redirect status with a Location, whatever the redirect limit.
    def redirect?(response)
      @policy.redirect_statuses.include?(response.status) && !response.header('location').to_s.strip.empty?
    end

    def redirect_target(current, location)
      joined = @policy.sanitize_location(resolve_location(current, location.strip)).to_s
      target = Target.parse(joined, RedirectError)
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
      return verb if @policy.keep_method_statuses.include?(status) || verb == 'HEAD'
      status == 303 || verb == 'POST' ? 'GET' : verb
    end
  end
end
