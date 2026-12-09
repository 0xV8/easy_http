# easy_http_maker

A small HTTP client for Ruby 2.0 to 4.0 with verified TLS, request and total timeouts, response size limits and safe
redirects. No runtime dependencies. Version 1.0.0 replaces 0.0.1; the old `EASY_HTTP` interface still works but is
deprecated (see [Legacy usage](#legacy-usage-and-migration)).

## Installation

```
gem install easy_http_maker
```

or in a Gemfile:

```ruby
gem 'easy_http_maker', '~> 1.0'
```

## Quick start

```ruby
require 'easy_http_maker'

client = EasyHttpMaker::Client.new(read_timeout: 10, headers: { 'Authorization' => "Bearer #{token}" })

response = client.get('https://api.example.com/users', query: { page: 2 })
response.status          # => 200
response.header('content-type')
response.json            # => parsed body (raises EasyHttpMaker::ParseError when it is not JSON)

client.post('https://api.example.com/users', json: { name: 'Ada' }).raise_for_status!
client.put(url, form: { a: 1 })        # application/x-www-form-urlencoded
client.patch(url, body: 'raw bytes')   # application/octet-stream
```

Module helpers use a default client: `EasyHttpMaker.get(url, query: nil, headers: {})`, `.post`, `.put`, `.patch`,
`.delete`, `.head`, `.options` and `.request(method, url, ...)`.

## API summary

| Piece | Details |
|---|---|
| `Client.new(open_timeout: 10, read_timeout: 30, write_timeout: 30, deadline: nil, max_redirects: 5, max_response_bytes: 10 MiB, headers: {}, ca_file: nil, ca_path: nil)` | Immutable and thread-safe. `deadline` is the total seconds for the whole call, including redirects. `max_response_bytes: nil` means unlimited. |
| `get/head/delete/options(url, query:, headers:)` | |
| `post/put/patch(url, query:, headers:, json:, form:, body:)` | At most one of `json`, `form`, `body`. A `Content-Type` header you pass wins. |
| `Response` | `status`, `headers` (downcased names), `header(name)`, `header_values(name)`, `body`, `url`, `raw`, `success?`, `redirect?`, `client_error?`, `server_error?`, `json`, `raise_for_status!` |
| Errors | `EasyHttpMaker::Error` with `InvalidURLError`, `ConnectionError` (`TimeoutError`), `RedirectError` (`TooManyRedirects`), `ResponseTooLarge`, `ParseError`, `HTTPError` (`ClientError`, `ServerError`). `#original` holds the wrapped exception. |

`Response#body` is a binary (ASCII-8BIT) String exactly as received. Convert it when you know the charset, e.g.
`response.body.dup.force_encoding('UTF-8')` or `response.body.force_encoding(Encoding::ISO_8859_1).encode('UTF-8')`;
`Response#json` already treats the body as UTF-8.

Bad arguments (unsupported method, malformed headers, conflicting body options) raise `ArgumentError`.

## Legacy usage and migration

`require 'easy_http'` loads the gem and the 0.0.1 facade. It prints one deprecation notice to stderr per process and
will be removed in 2.0.

```ruby
require 'easy_http'
EASY_HTTP.get(url, options = {})   # also post, put, patch
```

Behaviour of the facade in 1.0.0:

* options `headers:` (Hash) and `body:` (Hash or Array sent as JSON, String sent raw) are now actually sent;
* a URL without a scheme now defaults to `https://` (0.0.1 used `http://`);
* a 2xx response returns `nil` for an empty body, the parsed object for JSON objects and arrays, otherwise the body
  String; any other status raises the same Net::HTTP exception classes as before;
* network failures re-raise the original exception, too many redirects raise `ArgumentError`.

Migrating: replace `EASY_HTTP.get(url)` with `EasyHttpMaker::Client.new.get(url)` and read `response.status`,
`response.body` or `response.json`; use `raise_for_status!` instead of rescuing Net::HTTP exceptions.

## Ruby support

MRI 2.0.0 to 4.0, tested in CI on every minor version in between. The Ruby-version differences handled inside the gem
are listed in [CONTRIBUTING.md](CONTRIBUTING.md#compatibility-points).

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
  resend stays within it (Ruby 2.5 and later never resend).
* Short bodies (fewer bytes than Content-Length) are reported as `ConnectionError`.
* Header names and values are validated; CR, LF and NUL are rejected on every Ruby version. URLs with embedded
  credentials are rejected. Error messages and `inspect` never contain query strings or header values.
* The client does not decide which hosts you may call. If URLs come from users, filter destinations (SSRF) in your
  application; redirect limits reduce but do not solve that.

See [SECURITY.md](SECURITY.md) for reporting and supported versions.

## Documentation

* [Architecture overview](docs/architecture/overview.md)
* [Changelog](docs/releases/CHANGELOG.md)
* [Contract for 1.0.0](docs/contracts/v1.0.0-contract.md) and the [0.0.1 audit](docs/research/2026-12-09-audit.md)

## License

MIT. See [LICENSE](LICENSE).
