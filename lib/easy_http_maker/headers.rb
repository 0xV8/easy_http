# frozen_string_literal: true

module EasyHttpMaker
  # Header validation and case-insensitive merging (EH-14, EH-30). Internal.
  module Headers
    NAME = /\A[!\#$%&'*+\-.^_`|~0-9A-Za-z]+\z/.freeze
    FORBIDDEN_VALUE_CHARS = ["\r", "\n", "\0"].freeze

    module_function

    # Validated copy of +headers+. Names and values are copied into frozen
    # Strings and validated on the copy, so the caller cannot change them later.
    def normalize(headers)
      raise ArgumentError, 'headers must be a Hash' unless headers.is_a?(Hash)
      headers.each_with_object({}) do |(name, value), out|
        name = String.new(name.to_s).freeze
        value = String.new(value.to_s).freeze
        raise ArgumentError, "invalid header name: #{name.inspect}" unless valid_name?(name)
        raise ArgumentError, "invalid header value for #{name}" unless valid_value?(value)
        out.delete_if { |key, _| key.casecmp(name) == 0 }
        # Binary copies: Net::HTTP joins the header block into one String, which
        # raises when values have different non-ASCII encodings.
        out[name.b.freeze] = value.b.freeze
      end
    end

    # Names and values must be text in an ASCII-compatible encoding without
    # invalid bytes: matching or searching anything else raises (or, inside
    # Net::HTTP, fails later), so it is rejected the same way on every Ruby.
    def valid_name?(name)
      text?(name) && !(NAME =~ name).nil?
    end

    def valid_value?(value)
      text?(value) && FORBIDDEN_VALUE_CHARS.none? { |c| value.include?(c) }
    end

    def text?(string)
      string.encoding.ascii_compatible? && string.valid_encoding?
    end

    # Later sets win; names are compared case-insensitively.
    def merge(*sets)
      sets.each_with_object({}) do |set, out|
        set.each do |name, value|
          out.delete_if { |key, _| key.casecmp(name) == 0 }
          out[name] = value
        end
      end
    end

    def without(headers, names)
      headers.reject { |key, _| names.any? { |name| name.casecmp(key) == 0 } }
    end
  end

  private_constant :Headers
end
