# easy_http_maker

[![CI](https://github.com/0xV8/easy_http/actions/workflows/ci.yml/badge.svg)](https://github.com/0xV8/easy_http/actions/workflows/ci.yml) [![Gem Version](https://img.shields.io/gem/v/easy_http_maker)](https://rubygems.org/gems/easy_http_maker)

A small HTTP client for Ruby 2.0 to 4.0 with verified TLS, request and total timeouts, response size limits and safe
redirects. No runtime dependencies. Version 1.0.0 replaces 0.0.1; the old `EASY_HTTP` interface still works but is
deprecated (see [Legacy usage](#legacy-usage-and-migration)).

Source code: [GitHub](https://github.com/0xV8/easy_http) | [Issues](https://github.com/0xV8/easy_http/issues) | [Changelog](https://github.com/0xV8/easy_http/blob/master/docs/releases/CHANGELOG.md)

## Installation

```
gem install easy_http_maker
```

or in a Gemfile:

```ruby
gem 'easy_http_maker', '~> 1.0'
```

## Quick start

Copy, paste and run; the examples use public endpoints and need no account.

```ruby
require 'easy_http_maker'

client = EasyHttpMaker::Client.new(read_timeout: 10)

# GET with a query string, then read the JSON body
response = client.get('https://api.github.com/repos/ruby/ruby', query: { per_page: 1 })
response.status                    # => 200
response.header('content-type')    # => "application/json; charset=utf-8"
data = response.json               # parsed body (raises EasyHttpMaker::ParseError when it is not JSON)
puts data['full_name']

# POST a JSON body (the Content-Type is set for you)
reply = client.post('https://httpbin.org/post', json: { name: 'Ada' })
puts reply.json['json']            # => {"name"=>"Ada"}

# Other body types
client.put('https://httpbin.org/put', form: { a: 1 })          # application/x-www-form-urlencoded
client.patch('https://httpbin.org/patch', body: 'raw bytes')   # application/octet-stream
```

Send a header such as a token with `EasyHttpMaker::Client.new(headers: { 'Authorization' => "Bearer #{ENV['API_TOKEN']}" })`.

### Error handling

A non-2xx status is not an error until you call `raise_for_status!`. Rescue the gem's own classes, most specific first:

```ruby
require 'easy_http_maker'

client = EasyHttpMaker::Client.new(open_timeout: 5, read_timeout: 10)

begin
  client.get('https://api.github.com/repos/ruby/does-not-exist').raise_for_status!
rescue EasyHttpMaker::ClientError => e     # 4xx
  puts "client error #{e.response.status}"
rescue EasyHttpMaker::ServerError => e     # 5xx
  puts "server error #{e.response.status}, try again later"
rescue EasyHttpMaker::ConnectionError => e # network failure or timeout (TimeoutError is a subclass)
  puts "network problem: #{e.message}"
rescue EasyHttpMaker::Error => e           # anything else from the gem: invalid URL, too many redirects, ...
  puts "request failed: #{e.class}: #{e.message}"
end
```

Coming from 0.0.1? See [Upgrading from 0.0.1](#upgrading-from-001).

Module helpers use a default client: `EasyHttpMaker.get(url, query: nil, headers: {})`, `.post`, `.put`, `.patch`,
`.delete`, `.head`, `.options` and `.request(method, url, ...)`.

## API summary

| Piece | Details |
|---|---|
| `Client.new(open_timeout: 10, read_timeout: 30, write_timeout: 30, deadline: nil, max_redirects: 5, max_response_bytes: 10 MiB, headers: {}, ca_file: nil, ca_path: nil, keep_alive: false)` | Immutable and thread-safe. `deadline` is the total seconds for the whole call, including redirects. `max_response_bytes: nil` means unlimited. `ca_file` / `ca_path` are read once, when the client is built (an unreadable one raises `ArgumentError`). `keep_alive: true` reuses connections, see below. |
| `Client#close` | Closes idle keep-alive connections; the client stays usable. |
| `get/head/delete/options(url, query:, headers:)` | |
| `post/put/patch(url, query:, headers:, json:, form:, body:)` | At most one of `json`, `form`, `body`. A `Content-Type` header you pass wins. |
| `Response` | `status`, `headers` (downcased names), `header(name)`, `header_values(name)`, `body`, `url`, `raw`, `success?`, `redirect?`, `client_error?`, `server_error?`, `json`, `raise_for_status!` |
| Errors | `EasyHttpMaker::Error` with `InvalidURLError`, `ConnectionError` (`TimeoutError`), `RedirectError` (`TooManyRedirects`), `ResponseTooLarge`, `ParseError`, `HTTPError` (`ClientError`, `ServerError`). `#original` holds the wrapped exception. |

`Response#body` is a binary (ASCII-8BIT) String exactly as received.
`Response#text` returns it as a UTF-8 String converted from the `charset` of the Content-Type (UTF-8 when absent or
unknown); bytes that do not map become U+FFFD. `Response#json` treats the body as UTF-8.

### Connection reuse

`Client.new(keep_alive: true)` keeps up to 4 idle connections per origin (scheme, host, port) and reuses them for
requests started within 2 seconds of the previous response (Net::HTTP's `keep_alive_timeout`). On this repository's
benchmark (`bench/`, Ruby 4.0) an HTTPS GET takes about 7.6× less CPU and 15× less time, a plain HTTP GET about 1.6×
less CPU. Rules:

* a connection is kept only after the whole response was read; it is closed after an error, a timeout, a deadline,
  the size limit or `Connection: close`;
* a request on a reused connection that fails before any response byte arrives (the server had closed it) is retried
  once on a new connection, within the `deadline`; this applies to GET, HEAD, PUT, DELETE and OPTIONS only. POST and
  PATCH raise `ConnectionError`, because the server may have processed them. On Ruby 2.0 to 2.4 Net::HTTP does that
  retry itself;
* a forked child never uses (or closes) the parent's connections; a thread-safe pool is shared by all threads of one
  client;
* `client.close` closes the idle connections; call it when you are done. `EASY_HTTP` and the module helpers
  (`EasyHttpMaker.get`) never keep connections alive. Inside a `Signal.trap` handler
  the facade and a default client work on Ruby 2.0 to 3.1 and on 4.0; on 3.2 to 3.4 Net::HTTP itself cannot (it locks
  a Mutex through Timeout), as with 0.0.1. Never use a `keep_alive: true` client (its pool needs a Mutex) or a
  `deadline:` client (it uses Timeout) in a trap handler.

Bad arguments (unsupported method, malformed headers, conflicting body options) raise `ArgumentError`.

## Legacy usage and migration

`require 'easy_http'` loads the gem, the 0.0.1 `EASY_HTTP` facade and the other names 0.0.1 defined
(`Easy_http_Request`, `Send_request`, `Easy_http_Response`, `Easy_http_Execption`, and the
`easy_http/request/*` and `easy_http/response/*` require paths). It will be removed in 2.0. The deprecation notice
goes to stderr once per process, and only when Ruby's deprecation warnings are on (`-W:deprecated`, or `-w` before
Ruby 2.7.2).

```ruby
require 'easy_http'
EASY_HTTP.get(url, options = {})   # also post, put, patch
EASY_HTTP.request_type(Net::HTTP::Delete, url, options = {})   # any Net::HTTPRequest class: DELETE, HEAD, OPTIONS, TRACE, PROPFIND...
```

Code written for 0.0.1 keeps running on 1.0 with the settings 0.0.1 had: `User-Agent: Ruby`, 60 second timeouts, no
size limit, Net::HTTP's own retry, every 3xx redirect with a Location followed (same method, headers and body, at most
9 redirects), the proxy that `Net::HTTP.start` chooses, a 2xx response returning `JSON.parse(body)` or `nil`, other
statuses raising the Net::HTTP error, network errors re-raised as the original exception, too many redirects raising
`ArgumentError`, bad URLs raising `URI::InvalidURIError`.

Migrating: replace `EASY_HTTP.get(url)` with `EasyHttpMaker::Client.new.get(url)` and read `response.status`,
`response.body` or `response.json`; use `raise_for_status!` instead of rescuing Net::HTTP exceptions.

### Upgrading from 0.0.1

* **Gemfile:** use `gem 'easy_http_maker', '~> 1.0'`. The constraint `'~> 0.0.1'` never resolves to 1.0.
* **Loading:** `Bundler.require` loads only `easy_http_maker` (the new API), as in 0.0.1. Keep `require 'easy_http'`,
  or write `gem 'easy_http_maker', '~> 1.0', require: 'easy_http'`, for `EASY_HTTP`.
* **Headers and bodies are now sent.** In 0.0.1 the `headers:` and `body:` options were ignored; check what your calls
  pass. A `Hash` or `Array` body is sent as JSON, a `String` as is; a body on a request that has none (GET, HEAD, TRACE and similar) is not sent, and neither is a Hash or Array that
  cannot be converted to UTF-8 JSON (every String in it is converted to UTF-8 first). A URL without a
  scheme still uses `http://` (a notice recommends `https://`).
* **`https://` verifies certificates and host names** (0.0.1 sent such requests in cleartext to port 443 in some
  cases). For private CAs use `EasyHttpMaker::Client.new(ca_file: ...)`.
* **Redirects:** relative Locations are followed (0.0.1 crashed); a redirect from https to http is refused;
  credentials are removed from the first cross-origin hop on.
* **No output on stdout** (0.0.1 printed the Content-Type). Input that 0.0.1 accepted but could not send is dropped
  with a one-line notice on stderr, each at most once: non-Hash options or headers, a header with an invalid name or
  a CR, LF or NUL in the value or an unusable encoding, `Accept-Encoding`, a body of another type, `user:password@` in the URL (send an
  `Authorization` header instead).
* **`Response#body` is raw** (ASCII-8BIT); `Response#text` decodes it. Net::HTTP removes `Content-Encoding` and
  `Content-Length` after it decompresses a body, so do not rely on them in `response.headers`.
* **Use `#original`, not `Exception#cause`,** to reach the wrapped exception: the gem's errors carry no `cause`
  (Ruby 2.0 has none) and `#original` works on every Ruby.
* **`keep_alive: true`** (see above) is opt-in and not available through `EASY_HTTP`.

## Ruby support

MRI 2.0.0 to 4.0, tested in CI on every minor version in between. The Ruby-version differences handled inside the gem
are listed in [CONTRIBUTING.md](https://github.com/0xV8/easy_http/blob/master/CONTRIBUTING.md#compatibility-points).

## Security notes

* TLS certificates and host names are always verified; there is no option to turn it off. Use `ca_file` / `ca_path`
  for private CAs.
* Redirects: at most `max_redirects` (default 5), only to http or https, never from https to http, and the
  Authorization, Cookie, Proxy-Authorization and Host headers are removed for the rest of the chain after the first
  cross-origin hop.
* Limits: connect, read and write timeouts (`write_timeout` is applied on Ruby 2.6 and later only), an optional total
  `deadline`, and a response size cap (default 10 MiB) that also applies after decompression. Without a `deadline`,
  response headers are bounded neither in total time nor in size; with one, the whole call (every redirect hop,
  connect, TLS, headers and body) is cut off at the deadline. The deadline is measured with `Time.now`, so a system
  clock jump shifts it.
* A per-operation timeout is applied only when it is at least 0.5 s shorter than the time left on the deadline;
  otherwise the deadline alone bounds that phase (two expiring timers could otherwise raise a stray exception in your
  code after the call returned). On Ruby 2.0 to 2.4 `open_timeout` is not applied at all while a `deadline` is set,
  because Net::HTTP there may reconnect mid-call under its own connect timer; the deadline bounds connecting instead.
  On Ruby 2.3 and earlier a deadline that fires while the TLS connection is being
  set up, right after the TCP connect, can leave that socket for the garbage collector to close.
* Use `deadline:` rather than wrapping calls in `Timeout.timeout`: the caller's timer and the gem's own are two timers
  on one thread, and when they expire together a stray exception can surface in your code after the call returned.
* On Ruby 2.0 to 2.4, Net::HTTP itself resends an idempotent request once after a per-operation timeout or a
  cut-off response and this cannot be disabled there, so a slow server can see two requests; with a `deadline` set the
  resend stays within it (Ruby 2.5 and later never resend). On Ruby 2.0 the resend of an https request fails inside
  Net::HTTP with an SSL error, so an https read timeout there surfaces as `ConnectionError` rather than its subclass
  `TimeoutError`; rescue `ConnectionError` to handle both on every Ruby.
* Short bodies (fewer bytes than Content-Length) are reported as `ConnectionError`.
* Header names and values are validated; CR, LF and NUL are rejected on every Ruby version. URLs with embedded
  credentials are rejected. Error messages and `inspect` never contain query strings or header values.
* The client does not decide which hosts you may call. If URLs come from users, filter destinations (SSRF) in your
  application; redirect limits reduce but do not solve that.

See [SECURITY.md](https://github.com/0xV8/easy_http/blob/master/SECURITY.md) for reporting and supported versions.

## Changelog

See [CHANGELOG.md](https://github.com/0xV8/easy_http/blob/master/docs/releases/CHANGELOG.md).

## Contributing and support

* [CONTRIBUTING.md](https://github.com/0xV8/easy_http/blob/master/CONTRIBUTING.md): setup, commands and rules for pull requests.
* [Discussions](https://github.com/0xV8/easy_http/discussions): questions and ideas.
* [Issues](https://github.com/0xV8/easy_http/issues): bug reports and feature requests.
* [SECURITY.md](https://github.com/0xV8/easy_http/blob/master/SECURITY.md): report vulnerabilities privately.
* [Code of conduct](https://github.com/0xV8/easy_http/blob/master/.github/CODE_OF_CONDUCT.md).

## License

MIT. See [LICENSE](https://github.com/0xV8/easy_http/blob/master/LICENSE).
