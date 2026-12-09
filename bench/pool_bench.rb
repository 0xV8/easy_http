# frozen_string_literal: false
#
# Cost of one take plus one give-back on the keep-alive pool while many other
# origins hold idle connections (EH-47: it must not grow with their number).
# Usage: ruby -I<repo>/lib bench/pool_bench.rb
require 'net/http'
require 'easy_http_maker'

Pool = EasyHttpMaker.const_get(:Pool)
PAIRS = 2000

def clock
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

puts format('%-14s %s', 'idle origins', 'microseconds per take + give-back')
[1, 10, 100, 1000].each do |origins|
  pool = Pool.new
  http = Net::HTTP.new('hot.invalid', 80)
  origins.times { |index| pool.checkin(['http', "host#{index}.invalid", 80], Net::HTTP.new("host#{index}.invalid", 80)) }
  hot = ['http', 'hot.invalid', 80]
  pool.checkin(hot, http)
  best = 3.times.map do
    started = clock
    PAIRS.times { pool.checkin(hot, pool.checkout(hot)) }
    (clock - started) / PAIRS * 1e6
  end.min
  puts format('%-14d %.1f', origins, best)
end
