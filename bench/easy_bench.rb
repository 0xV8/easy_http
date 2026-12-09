# frozen_string_literal: false
#
# Per-request wall time, CPU time and allocated objects of easy_http_maker
# against raw Net::HTTP (a new connection per request, and one persistent
# connection). `keep` is Client.new(keep_alive: true). CPU time and objects are
# the reliable metrics on a shared host.
# Usage: ruby -I<repo>/lib bench/easy_bench.rb INFO_JSON [OUT_JSON]  (or bench/run_easy.sh)
require 'json'; require 'net/http'; require 'openssl'; require 'timeout'
require 'easy_http_maker'; require 'easy_http'
$VERBOSE = nil
info = JSON.parse(File.read(ARGV[0]))
HP, SP, CA = info['http'], info['https'], info['ca']
def cpu
  Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
end

def wall
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
def measure(n)
  GC.start; GC.disable
  a0 = GC.stat(:total_allocated_objects); c0 = cpu; w0 = wall
  n.times { yield }
  w = wall - w0; c = cpu - c0; a = GC.stat(:total_allocated_objects) - a0
  GC.enable
  [w / n * 1e6, c / n * 1e6, a.to_f / n]   # us wall, us cpu, objects
end
def raw_new(scheme, port)
  h = Net::HTTP.new('127.0.0.1', port)
  if scheme == 'https'
    h.use_ssl = true; h.verify_mode = OpenSSL::SSL::VERIFY_PEER; h.ca_file = CA
  end
  h.open_timeout = 10; h.read_timeout = 30; h.write_timeout = 30
  h
end
client = EasyHttpMaker::Client.new(ca_file: CA)
dclient = EasyHttpMaker::Client.new(ca_file: CA, deadline: 20)
keep = EasyHttpMaker::Client.new(ca_file: CA, keep_alive: true)
keep_deadline = EasyHttpMaker::Client.new(ca_file: CA, keep_alive: true, deadline: 20)
u = ->(s, p, path) { "#{s}://127.0.0.1:#{p}#{path}" }
persist = {}
persist_for = ->(s, p) { persist[[s, p]] ||= raw_new(s, p).tap(&:start) }
raw_get = lambda do |s, p, path, body: nil|
  h = raw_new(s, p); r = h.request(Net::HTTP::Get.new(path)); r.body
end
raw_redirect = lambda do
  path = '/r1'
  3.times do
    h = raw_new('http', HP); r = h.request(Net::HTTP::Get.new(path)); path = r['location'] if r.code == '302'
  end
end
S = {
  'a http small GET' => [200, {
    lib: -> { client.get(u['http', HP, '/small']) },
    keep: -> { keep.get(u['http', HP, '/small']) },
    one: -> { raw_get['http', HP, '/small'] },
    per: -> { persist_for['http', HP].request(Net::HTTP::Get.new('/small')).body } }],
  'b https small GET' => [100, {
    lib: -> { client.get(u['https', SP, '/small']) },
    keep: -> { keep.get(u['https', SP, '/small']) },
    one: -> { raw_get['https', SP, '/small'] },
    per: -> { persist_for['https', SP].request(Net::HTTP::Get.new('/small')).body } }],
  'c http 1MiB GET' => [60, {
    lib: -> { client.get(u['http', HP, '/big']) },
    keep: -> { keep.get(u['http', HP, '/big']) },
    one: -> { raw_get['http', HP, '/big'] },
    per: -> { persist_for['http', HP].request(Net::HTTP::Get.new('/big')).body } }],
  'd http POST json' => [200, {
    lib: -> { client.post(u['http', HP, '/echo'], json: { 'a' => 1, 'b' => [1, 2] }) },
    keep: -> { keep.post(u['http', HP, '/echo'], json: { 'a' => 1, 'b' => [1, 2] }) },
    one: -> { r = Net::HTTP::Post.new('/echo', 'Content-Type' => 'application/json'); r.body = JSON.generate('a' => 1, 'b' => [1, 2]); raw_new('http', HP).request(r).body },
    per: -> { r = Net::HTTP::Post.new('/echo', 'Content-Type' => 'application/json'); r.body = JSON.generate('a' => 1, 'b' => [1, 2]); persist_for['http', HP].request(r).body } }],
  'e http GET deadline' => [200, {
    lib: -> { dclient.get(u['http', HP, '/small']) },
    keep: -> { keep_deadline.get(u['http', HP, '/small']) },
    one: -> { Timeout.timeout(19.5) { raw_get['http', HP, '/small'] } },
    per: -> { Timeout.timeout(19.5) { persist_for['http', HP].request(Net::HTTP::Get.new('/small')).body } } }],
  'f http 2-hop redirect' => [100, {
    lib: -> { client.get(u['http', HP, '/r1']) },
    keep: -> { keep.get(u['http', HP, '/r1']) },
    one: -> { raw_redirect.call },
    per: -> { h = persist_for['http', HP]; h.request(Net::HTTP::Get.new('/r1')); h.request(Net::HTTP::Get.new('/r2')); h.request(Net::HTTP::Get.new('/small')).body } }],
  'g legacy EASY_HTTP.get' => [200, {
    lib: -> { EASY_HTTP.get(u['http', HP, '/small']) },
    keep: -> { keep.get(u['http', HP, '/small']) },
    one: -> { raw_get['http', HP, '/small'] },
    per: -> { persist_for['http', HP].request(Net::HTTP::Get.new('/small')).body } }]
}
$stderr.reopen(File::NULL)
res = {}
S.each do |name, (n, procs)|
  procs.each_value { |pr| 20.times { pr.call } } # warmup
  procs.each do |k, pr|
    runs = 3.times.map { measure(n, &pr) }
    med = runs.transpose.map { |c| c.sort[1] }
    res["#{name}|#{k}"] = med
  end
end
File.write(ARGV[1] || '/dev/stdout', JSON.pretty_generate(res))
$stdout.puts format('%-24s %-5s %9s %9s %8s', 'scenario', 'kind', 'wall us', 'cpu us', 'objects')
res.each do |key, (wall_us, cpu_us, objects)|
  name, kind = key.split('|')
  $stdout.puts format('%-24s %-5s %9.0f %9.0f %8.0f', name, kind, wall_us, cpu_us, objects)
end
