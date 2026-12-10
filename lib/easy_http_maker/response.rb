# frozen_string_literal: true

require 'json'
require_relative 'errors'

module EasyHttpMaker
  # Immutable view of a finished HTTP exchange.
  class Response
    # quirks_mode lets json 1.x (Ruby 2.0-2.3) accept scalar documents;
    # newer json versions ignore it.
    JSON_OPTIONS = { create_additions: false, quirks_mode: true, allow_duplicate_key: true }.freeze

    CHARSET = /charset\s*=\s*"?([^";\s]+)/i.freeze
    REPLACEMENT = "\uFFFD"
    # Encoding the text is passed through; a same-encoding encode replaces nothing.
    PIVOTS = Hash.new(Encoding::UTF_16LE).merge(Encoding::UTF_16LE => Encoding::UTF_16BE).freeze
    LOSSY = { invalid: :replace, undef: :replace, replace: REPLACEMENT }.freeze

    attr_reader :status, :headers, :body, :url, :raw

    # The URL without its query string, safe for messages and logs.
    def self.display_url(url)
      url.to_s.sub(/\?.*\z/m, '')
    end

    def initialize(raw, url, body)
      @raw = raw
      @status = raw.code.to_i
      @headers = collect_headers(raw)
      @body = body
      @url = url
    end

    def header(name)
      @headers[name.to_s.downcase]
    end

    def header_values(name)
      @raw.get_fields(name.to_s) || []
    end

    def success?
      status.between?(200, 299)
    end

    def redirect?
      status.between?(300, 399)
    end

    def client_error?
      status.between?(400, 499)
    end

    def server_error?
      status.between?(500, 599)
    end

    def json
      error = nil
      begin
        return parse_json
      rescue JSON::ParserError => e
        error = e
      end
      raise ParseError.new('response body is not valid JSON', error)
    end

    # The body as UTF-8 text (EH-65): converted from the Content-Type charset
    # (UTF-8 when absent or unknown to Ruby), bytes that do not map become
    # U+FFFD. Converting through UTF-16 is what makes the replacement happen
    # for UTF-8 input too (a same-encoding encode replaces nothing) without
    # String#scrub, which Ruby 2.0 lacks. Always a new String.
    def text
      decoded, failure = attempt_text(charset_encoding)
      decoded, = attempt_text(Encoding::UTF_8) if failure
      decoded
    end

    def raise_for_status!
      message = "HTTP #{status} for #{self.class.display_url(url)}"
      raise ClientError.new(message, self) if client_error?
      raise ServerError.new(message, self) if server_error?
      self
    end

    def inspect
      "#<#{self.class} #{status} #{self.class.display_url(url)}>"
    end

    private

    def collect_headers(raw)
      headers = {}
      raw.each_header { |name, value| headers[name] = value }
      headers.freeze
    end

    def charset_encoding
      name = header('content-type').to_s[CHARSET, 1]
      return Encoding::UTF_8 unless name
      Encoding.find(name) || Encoding::UTF_8
    rescue ArgumentError
      Encoding::UTF_8
    end

    # Returns [text, failure]; Ruby has no converter for some encodings.
    def attempt_text(encoding)
      source = body.dup.force_encoding(encoding)
      [source.encode(PIVOTS[encoding], **LOSSY).encode(Encoding::UTF_8, **LOSSY), nil]
    rescue EncodingError => e
      [nil, e]
    end

    def parse_json
      text = body.dup.force_encoding(Encoding::UTF_8)
      raise JSON::ParserError, 'invalid or empty JSON body' unless text.valid_encoding? && !text.empty?
      JSON.parse(text, JSON_OPTIONS)
    end
  end
end
