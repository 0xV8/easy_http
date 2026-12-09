# frozen_string_literal: true

require 'json'
require 'net/http'
require 'uri'
require_relative '../easy_http_maker'
require_relative 'legacy_session'
require_relative 'legacy_statuses'

# The names 0.0.1 defined, kept as a thin layer over the library (EH-89).
module Easy_http_Response
  SESSION = EasyHttpMaker.const_get(:LegacySession)
  private_constant :SESSION

  class Http_response
    def initialize(response)
      raise ArgumentError, 'invalid response' if response.nil?
      @response = response
    end

    def parse_body
      rs_json
    end

    def rs_json
      SESSION.parse(@response)
    end
  end
end

module Send_request
  SESSION = EasyHttpMaker.const_get(:LegacySession)
  private_constant :SESSION

  class Connection_Adapter
    # 0.0.1: follows at most +limit - 1+ redirects; the result is the parsed body.
    def self.connect(http_method, url, options, limit = 10)
      raise ArgumentError, 'too many HTTP redirects' if limit == 0
      SESSION.run(http_method, url, options, limit)
    end

    def self.normalize_url(url)
      SESSION.normalize_url(url)
    end

    def self.response_parser(response)
      Easy_http_Response::Http_response.new(response).parse_body
    end
  end
end

module Easy_http_Request
  class Request
    include Send_request

    def initialize(http_method, url, option = {})
      SESSION.check(http_method, url)
      @http_method = http_method
      @option = option
      @url = url
    end

    def connect
      Send_request::Connection_Adapter.connect(@http_method, @url, @option)
    end
  end
end

# Deprecated: use EasyHttpMaker::Client.
class EASY_HTTP
  include Easy_http_Request

  def self.get(url, options = {})
    request_type Net::HTTP::Get, url, options
  end

  def self.post(url, options = {})
    request_type Net::HTTP::Post, url, options
  end

  def self.put(url, options = {})
    request_type Net::HTTP::Put, url, options
  end

  def self.patch(url, options = {})
    request_type Net::HTTP::Patch, url, options
  end

  # 0.0.1's public method, and its only way to send DELETE, HEAD or OPTIONS.
  def self.request_type(http_method, url, options = {})
    Easy_http_Request::Request.new(http_method, url, options).connect
  end

  def body_parser(body = {})
    body.to_json
  end
end
