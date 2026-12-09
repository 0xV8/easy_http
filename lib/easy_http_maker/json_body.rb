# frozen_string_literal: true

require 'json'

module EasyHttpMaker
  # JSON generation that behaves the same on every Ruby and json version
  # (EH-12, EH-82). Internal.
  #
  # json before 2.6 raises EncodingError (not a JSON::JSONError) for a binary or
  # non-UTF-8 String, json 2.9 and later print a warning for a binary String
  # that is valid UTF-8, and json 3.0 will raise. So every String in the value
  # is converted to UTF-8 first: a binary String that is valid UTF-8 is taken as
  # UTF-8, a String in another encoding is transcoded. Only String text is
  # controlled here: numbers, Symbols and other objects are written by json
  # itself, so their formatting (and any warning) follows the installed json.
  module JsonBody
    FAILURE = 'json value cannot be converted to UTF-8 JSON'

    # json's default max_nesting: what JSON.generate accepts does not change, and a
    # cyclic or very deep value fails here instead of with SystemStackError.
    MAX_NESTING = 100

    module_function

    # Returns [json, failure]; failure is nil on success. The error messages of
    # the underlying libraries can quote the value, so they are not passed on.
    def attempt(value)
      [JSON.generate(utf8(value), quirks_mode: true), nil]
    rescue JSON::JSONError, EncodingError => e
      [nil, e]
    end

    # The JSON text, or ArgumentError with a fixed message (never the value).
    def generate(value)
      json, failure = attempt(value)
      raise ArgumentError, FAILURE if failure
      json
    end

    def utf8(value, depth = 0)
      case value
      when String then text(value)
      when Hash then nested(depth) { |deeper| value.each_with_object({}) { |(k, v), out| out[utf8(k, deeper)] = utf8(v, deeper) } }
      when Array then nested(depth) { |deeper| value.map { |item| utf8(item, deeper) } }
      else value
      end
    end

    def nested(depth)
      raise JSON::NestingError, 'nesting is too deep' if depth >= MAX_NESTING
      yield depth + 1
    end

    def text(string)
      source = string.encoding == Encoding::ASCII_8BIT ? Encoding::UTF_8 : string.encoding
      converted = string.dup.force_encoding(source).encode(Encoding::UTF_8)
      raise EncodingError, 'invalid byte sequence' unless converted.valid_encoding?
      converted
    end
  end

  private_constant :JsonBody
end
