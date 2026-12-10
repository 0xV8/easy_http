# frozen_string_literal: true

require 'net/http'
require_relative 'deprecation'
require_relative 'target'
require_relative 'transport'
require_relative 'version'

module EasyHttpMaker
  # The behaviours that differ between the public Client and the client used
  # by the deprecated EASY_HTTP facade. Internal, not public API.
  class Policy
    REDIRECT_STATUSES = [301, 302, 303, 307, 308].freeze
    KEEP_METHOD_STATUSES = [307, 308].freeze

    def inspect
      "#<#{self.class}>"
    end

    # The methods accepted by Client#request and the Net::HTTPRequest class that
    # builds a request for one of them.
    def verbs
      Transport::REQUEST_CLASSES.keys
    end

    def request_class(verb)
      Transport::REQUEST_CLASSES.fetch(verb)
    end

    # Statuses followed when a Location is present.
    def redirect_statuses
      REDIRECT_STATUSES
    end

    # Statuses that keep the method and body of the request.
    def keep_method_statuses
      KEEP_METHOD_STATUSES
    end

    def default_headers
      { 'User-Agent' => "easy_http_maker/#{VERSION}" }
    end

    # Extra arguments for Net::HTTP.new (proxy settings); none keeps its default.
    def proxy_args
      []
    end

    # Whether Net::HTTP's own retries are switched off (EH-41).
    def limit_retries?
      true
    end

    # Applied to every redirect target before it is validated.
    def sanitize_location(uri)
      uri
    end
  end

  # The 0.0.1 profile used by EASY_HTTP (EH-84, EH-85): Net::HTTP's defaults,
  # every 3xx with a Location is followed with the same method and body, and
  # user information in a Location is dropped. It builds requests from the
  # Net::HTTPRequest class the caller passed (EH-80), so any RFC 7230 method
  # token works, not only the seven standard ones.
  class LegacyPolicy < Policy
    ALL_REDIRECTS = (300..399).to_a.freeze

    # Net::HTTP.start(host, port), which 0.0.1 called, passes this as the proxy
    # argument: :ENV on Ruby 2.5 and later, nil before. Found once by calling
    # start on a subclass whose new throws that argument; nothing connects.
    PROXY_PROBE = Class.new(Net::HTTP) do
      def self.new(_address, _port = nil, proxy = nil, *_rest)
        throw :easy_http_proxy_probe, proxy
      end
    end
    PROXY_ARGS = [catch(:easy_http_proxy_probe) { PROXY_PROBE.start('probe.invalid') }].freeze

    def initialize(request_class)
      @request_class = request_class
    end

    def verbs
      [@request_class::METHOD.upcase]
    end

    def request_class(_verb)
      @request_class
    end

    def redirect_statuses
      ALL_REDIRECTS
    end

    def keep_method_statuses
      ALL_REDIRECTS
    end

    def default_headers
      { 'User-Agent' => 'Ruby' }
    end

    def proxy_args
      PROXY_ARGS
    end

    def limit_retries?
      false
    end

    def sanitize_location(uri)
      return uri if uri.userinfo.nil?
      Deprecation.notice(:userinfo)
      Target.without_userinfo(uri)
    end
  end

  private_constant :Policy, :LegacyPolicy
end
