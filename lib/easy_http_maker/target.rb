# frozen_string_literal: true

require 'uri'
require_relative 'errors'

module EasyHttpMaker
  # URL validation and manipulation (EH-20, EH-21, EH-51). Internal.
  module Target
    SCHEMES = %w[http https].freeze

    module_function

    # Returns a validated copy of +url+ without fragment and with a non-empty
    # path. +error_class+ is raised for anything unacceptable; the raise happens
    # outside any rescue block so that no cause (which may hold the URL) is set.
    def parse(url, error_class)
      uri, failure = coerce(url, error_class)
      raise error_class.new('invalid URL', failure) if failure
      validate(uri, error_class)
      uri.fragment = nil
      uri.path = '/' if uri.path.empty?
      uri
    end

    def with_query(uri, query)
      return uri if query.nil?
      raise ArgumentError, 'query must be a Hash or an Array of pairs' unless query.is_a?(Hash) || query.is_a?(Array)
      parts = [uri.query, URI.encode_www_form(query)].reject { |part| part.to_s.empty? }
      uri.query = parts.join('&') unless parts.empty?
      uri
    end

    def same_origin?(left, right)
      origin(left) == origin(right)
    end

    def https?(uri)
      uri.scheme.downcase == 'https'
    end

    def origin(uri)
      [uri.scheme.downcase, uri.hostname.downcase, uri.port]
    end

    # A copy of +uri+ without user information.
    def without_userinfo(uri)
      clean = uri.dup
      clean.user = nil
      clean.password = nil
      clean
    end

    # Returns [uri, parse failure].
    def coerce(url, error_class)
      return attempt_parse(url) if url.is_a?(String)
      return [url.dup, nil] if url.is_a?(URI::HTTP)
      raise error_class, 'URL must be a String or a URI::HTTP'
    end

    def attempt_parse(url)
      [URI.parse(url), nil]
    rescue URI::InvalidURIError => e
      [nil, e]
    end

    def validate(uri, error_class)
      raise error_class, 'URL scheme must be http or https' unless SCHEMES.include?(uri.scheme.to_s.downcase)
      raise error_class, 'URL host is missing' if uri.host.to_s.empty?
      raise error_class, 'URLs with user information are not accepted' unless uri.userinfo.nil?
    end
  end

  private_constant :Target
end
