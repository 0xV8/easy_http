# frozen_string_literal: true

require 'timeout'
require_relative 'errors'

module EasyHttpMaker
  # Total time allowance for one call (EH-43). Internal.
  # Raised by the deadline guard. Deliberately not a Timeout::Error, so no
  # Net::HTTP retry clause catches it, while Net::HTTP's own `rescue => e`
  # still closes a half-open TLS socket. Converted to TimeoutError by Transport.
  class DeadlineExpired < StandardError; end
  private_constant :DeadlineExpired

  class Budget
    # A per-operation timeout is applied only when it is at least this much
    # shorter than the time left. Two timers expiring together on one thread
    # queue two asynchronous exceptions, and the second would surface in the
    # caller's code after the call returned.
    MARGIN = 0.5

    def initialize(seconds)
      @limit = seconds && Time.now.to_f + seconds
    end

    # Seconds left (always positive), or nil without a deadline. Raises
    # TimeoutError when the budget is spent. Reads the clock once.
    def remaining
      return nil unless @limit
      left = @limit - Time.now.to_f
      raise TimeoutError, 'deadline exceeded' unless left > 0
      left
    end

    # The per-operation timeout to give Net::HTTP, or nil to leave it unset so
    # that the guard alone bounds the phase.
    def cap(timeout, remaining, margin = MARGIN)
      return timeout unless remaining
      timeout if timeout < remaining - margin
    end

    # Runs the block inside the deadline, whatever it is waiting for.
    def guard(remaining, &block)
      return yield unless remaining
      Timeout.timeout(remaining, DeadlineExpired, &block)
    end
  end

  private_constant :Budget
end
