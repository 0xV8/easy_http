# frozen_string_literal: true

module EasyHttpMaker
  # Base class of every error raised by the gem. +original+ is the wrapped
  # low-level exception, when there is one.
  class Error < StandardError
    attr_reader :original

    def initialize(message = nil, original = nil)
      super(message)
      @original = original
    end
  end

  class InvalidURLError < Error; end
  class ConnectionError < Error; end
  class TimeoutError < ConnectionError; end
  class RedirectError < Error; end
  class TooManyRedirects < RedirectError; end
  class ResponseTooLarge < Error; end
  class ParseError < Error; end

  # Raised by Response#raise_for_status!; carries the offending response.
  class HTTPError < Error
    attr_reader :response

    def initialize(message = nil, response = nil)
      super(message)
      @response = response
    end
  end

  class ClientError < HTTPError; end
  class ServerError < HTTPError; end
end
