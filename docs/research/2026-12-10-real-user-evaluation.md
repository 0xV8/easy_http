# Real-user evaluation, second round (2026-12-10)

An independent tester built `easy_http_maker-1.0.0.gem` from a clean export of commit `abba168` (branch `release/v1.0.0`) with `gem build`, and installed it with `gem install --local --no-document` into an empty gem directory per Ruby. Every script ran from a directory outside the repository with `GEM_HOME` and `GEM_PATH` pointing at that directory, and first printed `Gem.loaded_specs['easy_http_maker'].full_gem_path` to show that the installed copy was in use.

Rubies: 4.0.7 (host), 2.0.0-p648, 2.4.10 and 3.3.14 (Docker). The new-user path ran on 4.0.7 and 2.0.0; the old-user path on 4.0.7, 2.4.10 and 3.3.14.

The old-user path ran the same scripts against 1.0.0 and against 0.0.1 itself (the `origin/master` export, loaded with `-I.../lib`, because the published 0.0.1 gem cannot be loaded). Because 0.0.1 sent `https://` URLs in cleartext, the comparison used a local HTTP server plus a few real http endpoints. The new-user path used real public endpoints (example.com, github.com, api.github.com, postman-echo.com, badssl.com), a little over 150 requests in total across the two Rubies (the target was about 120).

Earlier round: [2026-12-09 evaluation](2026-12-09-real-user-evaluation.md). Compatibility rules: [compatibility audit](2026-12-09-compatibility-audit.md).

## Scenarios

| Scenario | Result |
|---|---|
| README quick start on 4.0.7 and 2.0: GET, `status`, `header`, `body` (binary), `text`, `json`, `query:`, client headers, `raise_for_status!` | PASS |
| POST with `json:` and `form:`; PUT, PATCH, DELETE, HEAD and OPTIONS; module helpers; a Content-Type header you pass wins | PASS |
| `http://github.com` redirect followed; `max_redirects: 0` returns the 301; `TooManyRedirects`; https to http refused with `RedirectError` | PASS |
| `self-signed.badssl.com`, `expired.badssl.com`, `wrong.host.badssl.com` raise `ConnectionError` mentioning the certificate, with `#original` set | PASS |
| `open_timeout` against an unroutable address: `TimeoutError` after 1.0 s | PASS |
| `read_timeout: 1` against a 3 s delay on https, Ruby 4.0.7: `TimeoutError` in 1.0 s | PASS |
| `read_timeout: 1` against a 3 s delay on https, Ruby 2.0.0: expected `TimeoutError` | FAIL |
| `deadline: 2` against a 5 s delay: `TimeoutError` "deadline exceeded" after 2.0 s, on both Rubies | PASS |
| gzip decoded; `max_response_bytes` (also after decompression), `nil` and the default | PASS |
| JSON body holding binary-encoded and Latin-1 text reaches the echo service as UTF-8; nothing on stderr (both Rubies) | PASS |
| Header values in binary, Latin-1 and UTF-8 are sent without an exception (see note 1) | PASS |
| Argument checks (conflicting body options, unsupported method, CR/LF header, userinfo URL, ftp URL, unreadable `ca_file`); `ParseError`; no secret or query string in `inspect` or messages | PASS |
| `keep_alive: true`, 10 sequential https GETs: 2.3 s against 4.9 s (4.0.7) and 2.2 s against 6.4 s (2.0); `Client#close` is idempotent and the client stays usable | PASS |
| One client shared by 4 threads | PASS |
| Old code: `require 'easy_http'`, `EASY_HTTP.get/post/put/patch` with README-style options, scheme-less URLs, 2xx/4xx/5xx/204 results, on 4.0.7, 2.4 and 3.3 | PASS |
| Old code: body Hash with binary or Latin-1 text sent as UTF-8 JSON; a body that cannot be encoded dropped with a notice; unusable header dropped with a notice | PASS |
| Old code: 301, 302, 307 and mixed chains with absolute Locations keep the method; relative Locations followed (0.0.1 crashed) | PASS |
| Old code: `Connection_Adapter.connect` with limits 3, 2, 1, 0, nil, -1, 3.0, 10 and 100 against redirect chains of 0 to 12 hops matches 0.0.1 except where the audit documents a cap (see note 2) | PASS |
| Old code: `request_type` with `Delete`, `Head`, `Options`, `Trace`, `Propfind`, `Get`, `Post`; two-argument call | PASS |
| Old code: `Easy_http_Request`, `Send_request`, `Easy_http_Response`, `Easy_http_Execption`, the `easy_http/**` require paths and `CGI` | PASS |
| Old code: a call inside a `Signal.trap` handler works on 4.0.7 and 2.4; on 3.3 both versions fail with `ThreadError`, as the README says | PASS |
| Old code: error classes for connection refused and DNS failure unchanged | PASS |
| Old code: instance methods `EASY_HTTP#params_paser`, `#body_parse`, `#header_parse` (see note 3) | FAIL |
| Original reproductions (`easy_http_repro.rb`, `easy_http_repro_http.rb`): all bugs gone (see below) | PASS |
| Benchmarks (`bench/run_easy.sh`, Ruby 4.0.7): no figure slower than the recorded one by more than 20% (see below) | PASS |

Notes:

1. A Latin-1 header value is sent as its raw single byte, not converted to UTF-8; the echo server saw `caf\xE9` for it and `caf\xC3\xA9` for the binary and UTF-8 values. No exception was raised and the README does not promise more.
2. The only difference found in the limit tests is `limit = -1` against a 12-hop chain: 0.0.1 followed all of them, 1.0 raises `ArgumentError: too many HTTP redirects` after 9. The audit documents the cap at 9 redirects.
3. 0.0.1 defined these instance methods, but every call raised `NoMethodError` (`params` and `h` were never defined). In 1.0 `#body_parser` still works and returns the same JSON, but the three other methods are gone, so the `NoMethodError` message names `body_parse` instead of `params`. Neither the audit nor the README mentions it. No working code can depend on it.

## Failure on Ruby 2.0: https read timeout

```ruby
require 'easy_http_maker'
EasyHttpMaker::Client.new(read_timeout: 1).get('https://postman-echo.com/delay/3')
```

- **Ruby 4.0.7 and 2.4:** `EasyHttpMaker::TimeoutError` ("failed: Net::ReadTimeout").
- **Ruby 2.0.0:** after about 1.2 s, `EasyHttpMaker::ConnectionError: ... OpenSSL::SSL::SSLError: SSL_connect returned=1 errno=0 state=unknown state: wrong version number`, not a `TimeoutError`.
- **Cause:** raw Net::HTTP on 2.0 does the same (the resend after a read timeout reuses the TLS socket). The same call over plain http returns `TimeoutError` on 2.0.
- **Effect:** code that rescues `TimeoutError` does not catch it, but `ConnectionError` and `Error` do. The README documents Net::HTTP's resend on 2.0 to 2.4, not this error class.

## Old-user path, side by side

Run on 4.0.7, 2.4.10 and 3.3.14, 0.0.1 (left) against 1.0.0 (right). The results were the same on all three Rubies, apart from the Ruby-specific Net::HTTP differences noted.

| Call | 0.0.1 | 1.0.0 | Documented |
|---|---|---|---|
| Any call | prints `hello` and the Content-Type on stdout | nothing on stdout | upgrade notes |
| `get` 200 JSON, HTML (`nil`), text (`nil`), scalar (`42`), 404 and 500 (Net::HTTP error classes) | same | same | unchanged |
| `get` 204; `request_type(Head)` | `ArgumentError: invalid response` | `nil` | audit |
| `post/put/patch` with `body:` and `headers:` (string or symbol keys) | both ignored; empty body | headers and JSON or String body sent | upgrade notes |
| Body Hash with binary or Latin-1 text | empty body | UTF-8 JSON | audit |
| Body that cannot be encoded; unusable header; non-Hash options | ignored | dropped with a one-line stderr notice | upgrade notes |
| Header values in mixed encodings | ignored | sent | audit |
| `Accept-Encoding` header; body on GET; `user:password@` in URL | ignored | dropped with a notice | upgrade notes |
| Scheme-less URL | `http://` | `http://`, with a notice | audit |
| Relative redirect (301, 302, 307, chains) | crashes (`ArgumentError` or `InvalidURIError`) | followed | upgrade notes |
| Absolute redirect 300, 301, 302, 303, 307, 308 | followed with the same method, no body | followed with the same method, body and headers re-sent | audit |
| Redirect loop; 11 requests | `ArgumentError: too many HTTP redirects` | same; 10 requests (9 redirects) allowed in both | audit |
| `connect` limit 3, 0, nil, -1, 3.0, 10 | lazy countdown | identical results | audit |
| `connect` limit -1 over 12 redirects | follows all | `ArgumentError` after 9 | audit (cap) |
| `Easy_http_Execption::STATUSES`, `easy_http/request/*` and `easy_http/response/exception` paths | `NameError`, `LoadError` for some | loads | audit |
| `ftp://` and host-less URLs | `ArgumentError` or `NoMethodError` (3.3, 4.0) | `URI::InvalidURIError` | audit, README |
| Connection refused, DNS failure | `Errno::ECONNREFUSED`, `SocketError` | same | unchanged |
| `EASY_HTTP#params_paser`, `#body_parse`, `#header_parse` | `NoMethodError` | `NoMethodError` with another message | not documented (note 3) |
| `Signal.trap` handler, 4.0.7 and 2.4 | works | works | audit |
| `Signal.trap` handler, 3.3 | `ThreadError` | `ThreadError` | README |

## Original bug reproductions

Run against a local server, with the installed gem. 0.0.1 showed all the bugs below on the same scripts; 1.0.0 shows none.

| Bug seen in 0.0.1 | 1.0.0 |
|---|---|
| `hello` and the Content-Type printed on stdout | nothing printed |
| Relative redirect crashed (`ArgumentError: no host component for URI`) | followed; returns the JSON |
| `headers:` and `body:` never sent (server saw `Content-Length: 0`) | server saw `Content-Type: application/json`, `X-Token: abc` and the JSON body |
| `https://example.com` sent in cleartext: `Net::HTTPClientException 400 Bad Request` | request succeeds over verified TLS (`nil`: the page is HTML) |
| `http://github.com` crashed with `EOFError` | redirect followed; `nil` |
| 404 raises `Net::HTTPClientException` | unchanged, as documented |

## Speed

`bench/run_easy.sh` was run three times on Ruby 4.0.7, writing its results outside the repository, and compared with the "After (phase 2)" table in [the performance baseline](2026-12-09-performance-baseline.md) (medians).

- **Wall and CPU time:** 20 to 84% lower than the recorded figures in every row, including the raw Net::HTTP columns, so the host was less loaded than during the recording. No row was slower.
- **Objects per request:** within 0 to 8% of the recorded figures (the gem's rows 4 to 8% higher, for example 284 against 273 for POST with `json:`).
- **Ratios:** an https GET with `keep_alive: true` needs 9.7 times less CPU (2146 against 222 µs) and 12 times less wall time (3526 against 286 µs), against the documented 7.6 and 15. The legacy `EASY_HTTP.get` still costs about 0.4 ms of CPU per call.

## Verdict

The gem is installable and works as the README describes on Ruby 4.0.7 and 2.0.0, with one exception: on Ruby 2.0.0 a read timeout on an https request surfaces as `ConnectionError` wrapping an SSL error, not `TimeoutError`, because Net::HTTP's own resend breaks the TLS socket (Ruby 4.0.7 and 2.4 are correct; the `deadline:` path is correct on all). Old 0.0.1 code keeps running unchanged on 4.0.7, 2.4 and 3.3, and every difference from 0.0.1 found is in the audit or the upgrade notes, except the removal of three instance methods that never worked in 0.0.1, which changes only an exception message. The original bug reproductions are all fixed, and speed matches or beats the recorded figures.

## Resolution

- **Ruby 2.0 https read timeout:** Ruby 2.1, 2.2 and 2.3 were also checked against the same 3 s delay and return `TimeoutError`, so only Ruby 2.0 is affected, and plain Net::HTTP behaves the same there. The README now documents it: on Ruby 2.0 an https read timeout surfaces as `ConnectionError`, the parent class of `TimeoutError`.
- **The three 0.0.1 instance methods:** they never worked in 0.0.1, so no code can depend on them; the compatibility audit now lists them.
