# frozen_string_literal: true

require 'json'
require 'net/http'
require 'uri'
require_relative 'client'
require_relative 'deprecation'
require_relative 'headers'
require_relative 'json_body'
require_relative 'policy'
require_relative 'target'

module EasyHttpMaker
  # One call of the deprecated EASY_HTTP facade: validates the 0.0.1 arguments,
  # drops input that cannot be sent (with a notice, never an error), runs the
  # request on a client with the 0.0.1 profile (EH-84, EH-85) and maps results
  # and errors to what 0.0.1 returned and raised (EH-86, EH-87). Internal.
  module LegacySession
    STANDARD_VERBS = Transport::REQUEST_CLASSES.keys.freeze
    BODYLESS_VERBS = %w[GET HEAD].freeze
    SCHEME = %r{\A[a-z][a-z0-9+.-]*://}i.freeze
    TIMEOUT = 60
    MAX_REDIRECT_MESSAGE = 'too many HTTP redirects'

    module_function

    # 0.0.1's argument checks, in its order: the method first, then the URL. The
    # method is any Net::HTTPRequest class whose METHOD is an RFC 7230 token.
    def check(http_method, url)
      raise ArgumentError, 'Http Method Not Found!' unless request_class?(http_method)
      raise ArgumentError, 'URL Not Found!' if url.nil?
      nil
    end

    def request_class?(http_method)
      http_method.is_a?(Class) && http_method <= Net::HTTPRequest && http_method.const_defined?(:METHOD) &&
        http_method::METHOD.is_a?(String) &&
        Headers.valid_name?(http_method::METHOD)
    end

    # 0.0.1's http:// default for a URL without a scheme.
    def normalize_url(url)
      url = url.to_s
      return url if SCHEME =~ url
      Deprecation.notice(:scheme)
      "http://#{url}"
    end

    # Runs the call and returns [result]; replacement errors are raised after
    # the rescue block so Ruby attaches no cause (it could carry a URL, and
    # re-raising the original inside it loops on Ruby 2.1 to 2.3).
    def run(http_method, url, options, limit)
      Deprecation.warn_once
      check(http_method, url)
      redirects = redirect_budget(limit)
      failure = nil
      begin
        client, response = send_request(http_method, url, options, redirects)
        return interpret(client, response, redirects, limit)
      rescue ConnectionError => e
        failure = e.original || e
      rescue TooManyRedirects
        failure = ArgumentError.new(MAX_REDIRECT_MESSAGE)
      rescue InvalidURLError, RedirectError => e
        failure = URI::InvalidURIError.new(e.message)
      end
      raise failure
    end

    def send_request(http_method, url, options, redirects)
      verb = http_method::METHOD.upcase
      options = clean_options(options)
      headers = clean_headers(option(options, :headers))
      payload, content_type = clean_body(option(options, :body), http_method, verb)
      headers = Headers.merge({ 'Content-Type' => content_type }, headers) if content_type
      client = client(http_method, redirects)
      response = client.request(verb, strip_userinfo(normalize_url(url)), headers: headers, body: payload)
      [client, response]
    end

    # 2xx: 0.0.1's JSON.parse, nil when it raises; other statuses raise the
    # Net::HTTP error of the running Ruby. A redirect the limit forbids is the
    # "too many redirects" error (the client returns it unchanged at 0).
    def interpret(client, response, redirects, limit)
      refuse_redirect(limit) if redirects.zero? && client.send(:redirect?, response)
      response.raw.error! unless response.success?
      parse(response.body)
    end

    # 0.0.1 counted +limit+ down once per redirect it followed and raised at 0, so
    # a whole number above 0 allows limit - 1 redirects (3.0 counts like 3), and a
    # limit that never reaches 0 (negative, fractional, NaN) was unbounded; here at
    # most 9. Anything that is not a Number only fails when a redirect arrives.
    def redirect_budget(limit)
      return 0 unless limit.is_a?(Numeric)
      limit > 0 && limit % 1 == 0 ? limit.to_i - 1 : 9
    end

    # The limit 0.0.1 would reach with this redirect is 0, so it raised; for a
    # non-Number the subtraction itself failed there (NoMethodError), and does here.
    def refuse_redirect(limit)
      _remaining = limit - 1
      raise ArgumentError, MAX_REDIRECT_MESSAGE
    end

    def parse(body)
      JSON.parse(body, create_additions: false)
    rescue StandardError
      nil
    end

    def client(http_method, redirects)
      Client.send(:build, LegacyPolicy.new(http_method),
                  open_timeout: TIMEOUT, read_timeout: TIMEOUT, write_timeout: TIMEOUT, deadline: nil,
                  max_redirects: redirects, max_response_bytes: nil, headers: {}, ca_file: nil, ca_path: nil,
                  keep_alive: false)
    end

    # user:password@ was never sent by 0.0.1. A URL that does not parse is passed
    # on unchanged: the Client rejects it with a message that quotes no part of it.
    def strip_userinfo(url)
      uri, failure = Target.coerce(url, InvalidURLError)
      return url if failure || uri.userinfo.nil?
      Deprecation.notice(:userinfo)
      Target.without_userinfo(uri).to_s
    end

    def clean_options(options)
      return options if options.is_a?(Hash)
      Deprecation.notice(:options) unless options.nil?
      {}
    end

    def option(options, key)
      options[key] || options[key.to_s]
    end

    def clean_headers(headers)
      return {} if headers.nil?
      return dropped(:headers, {}) unless headers.is_a?(Hash)
      headers.each_with_object({}) do |(name, value), cleaned|
        name = name.to_s
        value = value.to_s
        if Headers.valid_name?(name) && name.casecmp('accept-encoding') == 0
          Deprecation.notice(:accept_encoding)
        elsif Headers.valid_name?(name) && Headers.valid_value?(value)
          cleaned[name] = value
        else
          Deprecation.notice(:header)
        end
      end
    end

    # Returns [payload, content type].
    def clean_body(body, http_method, verb)
      return [nil, nil] if body.nil?
      return dropped(:body_method, [nil, nil]) if bodyless?(http_method, verb)
      case body
      when Hash, Array then json_body(body)
      when String then [body, nil]
      else dropped(:body_type, [nil, nil])
      end
    end

    # GET and HEAD never carry a body; beyond the standard methods the request
    # class says (TRACE has none, PROPFIND has).
    def bodyless?(http_method, verb)
      BODYLESS_VERBS.include?(verb) || (!STANDARD_VERBS.include?(verb) && !http_method::REQUEST_HAS_BODY)
    end

    def json_body(body)
      json, failure = JsonBody.attempt(body)
      failure ? dropped(:body_json, [nil, nil]) : [json, 'application/json']
    end

    def dropped(notice, result)
      Deprecation.notice(notice)
      result
    end
  end

  private_constant :LegacySession
end
