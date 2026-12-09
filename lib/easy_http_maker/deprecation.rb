# frozen_string_literal: true

module EasyHttpMaker
  # Writes a deprecation notice to stderr once per process.
  module Deprecation
    MESSAGE = '[easy_http_maker] DEPRECATION: EASY_HTTP is deprecated; ' \
              'use EasyHttpMaker::Client (see README). It will be removed in 2.0.'

    @mutex = Mutex.new
    @warned = false

    class << self
      def warn_once
        @mutex.synchronize do
          unless @warned
            @warned = true
            $stderr.puts(MESSAGE)
          end
        end
        nil
      end

      # Lets tests observe the notice again.
      def reset!
        @mutex.synchronize { @warned = false }
        nil
      end
    end
  end
end
