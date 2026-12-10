# frozen_string_literal: true

# Starts the HTTP and HTTPS test servers in this process and writes their ports
# and the CA file to a JSON file. Usage: ruby bench/easy_server.rb INFO_JSON
$LOAD_PATH.unshift File.expand_path('../test', __dir__)
require 'json'
require 'support/test_server'
require 'support/tls'

small = JSON.generate('id' => 1, 'name' => 'widget', 'tags' => %w[a b c], 'ok' => true)
big = 'x' * (1024 * 1024)
handler = lambda do |request|
  case request.path
  when '/small', '/echo' then [200, { 'Content-Type' => 'application/json' }, small]
  when '/big' then [200, { 'Content-Type' => 'application/octet-stream' }, big]
  when '/r1' then [302, { 'Location' => '/r2' }, '']
  when '/r2' then [302, { 'Location' => '/small' }, '']
  else [404, {}, 'nf']
  end
end
http = TestServer.new({}, &handler).start
https = TestServer.new({ tls: Tls.identity }, &handler).start
File.write(ARGV[0], JSON.generate('http' => http.port, 'https' => https.port, 'ca' => Tls.ca_file))
sleep
