# frozen_string_literal: true

module EasyHttpMaker
  # Deprecation and operational notices of the EASY_HTTP facade. Everything goes
  # through Kernel#warn, so `$VERBOSE = nil` silences it and Warning.warn hooks
  # receive it. Each text is written at most once per process.
  module Deprecation
    MESSAGE = '[easy_http_maker] DEPRECATION: EASY_HTTP is deprecated; ' \
              'use EasyHttpMaker::Client (see README). It will be removed in 2.0.'

    PREFIX = '[easy_http_maker] NOTICE: '

    # Fixed texts: never a URL, header value or body.
    NOTICES = {
      scheme: 'a URL without a scheme uses http:// as in 0.0.1; write https:// where the server supports it. ' \
              'Headers and bodies passed in the options are now sent.',
      userinfo: 'user:password@ in a URL is removed and not sent, as in 0.0.1; send credentials in an ' \
                'Authorization header.',
      options: 'options that are not a Hash were ignored.',
      headers: 'headers that are not a Hash were ignored.',
      header: 'a header with an invalid name or value (CR, LF, NUL or an unusable encoding) was not sent.',
      accept_encoding: 'Accept-Encoding was not sent, so Net::HTTP negotiates and decompresses the response.',
      body_type: 'a body that is not a Hash, Array or String was not sent.',
      body_method: 'a body on a request that has none (GET, HEAD, TRACE and similar) was not sent.',
      body_json: 'a body that cannot be converted to JSON was not sent.'
    }.freeze

    @mutex = Mutex.new
    @seen = {}

    class << self
      # Only when Ruby's deprecation warnings are on: Warning[:deprecated] where
      # it exists (Ruby 2.7.2 and later), else $VERBOSE.
      def warn_once
        return nil unless enabled?
        emit(:deprecation, MESSAGE)
      end

      def notice(key)
        emit(key, "#{PREFIX}#{NOTICES.fetch(key)}")
      end

      # Lets tests observe the texts again.
      def reset!
        @mutex.synchronize { @seen = {} }
        nil
      end

      private

      def enabled?
        has_reader = defined?(Warning) && Warning.respond_to?(:[])
        (has_reader && Warning[:deprecated]) || (!has_reader && $VERBOSE) ? true : false
      end

      # The decision is made under the Mutex, the write outside it: a
      # Warning.warn hook may call the gem again.
      def emit(key, text)
        warn(text) if fresh?(key)
        nil
      end

      def fresh?(key)
        @mutex.synchronize { first_time?(key) }
      rescue ThreadError
        # Inside a Signal.trap handler Ruby forbids locking a Mutex: decide without
        # it (at worst a notice prints twice) so the facade works there, as 0.0.1 did.
        first_time?(key)
      end

      def first_time?(key)
        return false if @seen[key]
        @seen[key] = true
      end
    end
  end
end
