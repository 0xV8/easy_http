# frozen_string_literal: true

require_relative '../easy_http_maker'
require_relative 'deprecation'

# Deprecated facade with the 0.0.1 interface; use EasyHttpMaker::Client.
class EASY_HTTP
  SCHEME = %r{\A[a-z][a-z0-9+.-]*://}i.freeze
  JSON_START = /\A\s*[\[{]/.freeze

  class << self
    %w[get post put patch].each do |verb|
      define_method(verb) { |url, options = {}| perform(verb, url, options) }
    end

    private

    # Replacement errors are raised after the rescue block, so Ruby does not
    # link them to the error they replace (re-raising +original+ from inside the
    # block creates a cause cycle on Ruby 2.1 to 2.3).
    def perform(verb, url, options)
      EasyHttpMaker::Deprecation.warn_once
      raise ArgumentError, 'URL Not Found!' if url.nil?
      options = {} if options.nil?
      raise ArgumentError, 'options must be a Hash' unless options.is_a?(Hash)
      failure = nil
      begin
        return interpret(send_request(verb, url, options))
      rescue EasyHttpMaker::ConnectionError => e
        failure = e.original || e
      rescue EasyHttpMaker::TooManyRedirects
        failure = ArgumentError.new('too many HTTP redirects')
      rescue EasyHttpMaker::InvalidURLError => e
        failure = URI::InvalidURIError.new(e.message)
      end
      raise failure
    end

    def send_request(verb, url, options)
      json, body = split_body(option(options, :body))
      EasyHttpMaker::Client.new(max_redirects: 10).request(
        verb, with_scheme(url), headers: option(options, :headers) || {}, json: json, body: body
      )
    end

    def option(options, key)
      options[key] || options[key.to_s]
    end

    # Returns [json, raw body].
    def split_body(body)
      case body
      when nil then [nil, nil]
      when Hash, Array then [body, nil]
      when String then [nil, body]
      else raise ArgumentError, 'body must be a Hash, Array, String or nil'
      end
    end

    # 0.0.1 defaulted to cleartext http://; 1.0 defaults to https://.
    def with_scheme(url)
      url = url.to_s
      SCHEME =~ url ? url : "https://#{url}"
    end

    def interpret(response)
      response.raw.error! unless response.success?
      body = response.body
      return nil if body.empty?
      return body unless JSON_START =~ body
      begin
        response.json
      rescue EasyHttpMaker::ParseError
        body
      end
    end
  end
end
