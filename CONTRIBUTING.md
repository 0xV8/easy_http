# Contributing

## How to contribute

* Questions and ideas: ask in [Discussions](https://github.com/0xV8/easy_http/discussions).
* Bugs: open an issue with the [bug report form](https://github.com/0xV8/easy_http/issues/new?template=bug_report.yml); feature ideas have a
  [feature request form](https://github.com/0xV8/easy_http/issues/new?template=feature_request.yml).
* Vulnerabilities: report them privately as described in [SECURITY.md](SECURITY.md), never in a public issue.
* First time here? Look for issues labelled
  [`good first issue`](https://github.com/0xV8/easy_http/labels/good%20first%20issue) or [`help wanted`](https://github.com/0xV8/easy_http/labels/help%20wanted).
* The flow: fork the repository, create a branch, make the change together with its tests, open a pull request,
  and make sure CI is green.
* Everyone taking part follows the [code of conduct](.github/CODE_OF_CONDUCT.md).

## Setup

```
bundle install        # rake, minitest and (Ruby >= 2.5) simplecov; Gemfile.lock is not committed
```

The unit suite needs no gems: `ruby -Ilib -Itest test/all.rb` works on a bare Ruby from 2.0 to 4.0.

## Commands

| Command | Purpose |
|---|---|
| `ruby -Ilib -Itest test/all.rb` or `rake` | unit suite |
| `rake coverage` | suite with the 100% line and branch gate (Ruby 4.0) |
| `WARNINGS_GATE=1 ruby -w -Ilib -Itest test/all.rb` | fails on any warning that points into `lib/`; needs Ruby 2.4 or later (`Warning.warn`), and `-w` also enables deprecation warnings on 2.7.2 and later (`-W:deprecated` is rejected by 2.4-2.6). CI runs it on 2.4-4.0; on 2.0-2.3 CI runs the suite under `ruby -w` |
| `COVERAGE=1 bundle exec ruby -Ilib -Itest test/errors_test.rb` | gate self-test (CC-22): one file alone must exit with status 2 |
| `rake package_smoke` | build the gem, install it into an empty GEM_HOME and use it from outside the repo |
| `EASY_HTTP_MAKER_LIVE=1 rake live` | opt-in checks against example.com and github.com |

## Rules

* Tests use real in-process servers (`test/support/test_server.rb`, TLS from `test/support/tls.rb`); nothing in the gem
  is stubbed or monkey-patched. Keys and certificates are generated at runtime and never committed.
* Coverage must stay at 100% line and branch with no waivers: no `nocov` in `lib/`, no SimpleCov filter except `/test/`.
* Every audit finding has a regression test whose name contains its ID (`EH-A*`); requirement IDs (`EH-*`, `CC-*`)
  are used in comments and test names.
* Code in `lib/` must run on Ruby 2.0: no required keyword arguments, `&.`, `<<~`, `Hash#to_h/compact/...`, `match?`
  and similar newer features (`test/lib_conventions_test.rb` checks the common ones). A public method
  that takes a positional Hash must not also take keywords.
* No `if`/`unless`/`case`/ternary on the Ruby version. Capability differences are data-driven.
* Tests go through `test/test_helper.rb`, which works with minitest 4.3 to 6.0: subclass `EasyHttpTest`, use
  `assert_nil` instead of `assert_equal nil`.

## Compatibility points

| Where | Difference | Handling |
|---|---|---|
| `Transport::SETTERS` | `Net::HTTP#write_timeout=` exists on Ruby >= 2.6, `max_retries=` on >= 2.5 | setters are selected once with `Net::HTTP.method_defined?`; missing ones are not applied |
| `Transport#read_body` | Net::HTTP (Ruby 2.0-2.4) retries idempotent requests and re-invokes the response block | buffer and counters are created inside each block call |
| `Transport#truncated?` | Net::HTTP accepts a body shorter than Content-Length | the gem raises `EOFError` (wrapped as `ConnectionError`) unless Net::HTTP decoded gzip/deflate |
| `Headers` | net/http validates CR/LF in headers only on newer Rubies | the gem validates names and values itself |
| `Client` / module helpers | Ruby 2.x turns a trailing Hash into keywords | public methods with a Hash positional argument (`EASY_HTTP.get`) take no keywords |
| `Budget` | no monotonic clock API on 2.0 | wall clock via `Time.now`; the deadline wraps each hop in `Timeout.timeout` |
| `Transport::OPEN_MARGIN` | Ruby < 2.5 has no `max_retries=` and reconnects mid-hop under its own open timer | the open timeout is never set under a deadline there (infinite margin, decided from `method_defined?`); the guard alone bounds connects |
| `Budget` | Net::HTTP times the TCP connect out itself before Ruby 4.0; two timers firing together leak a second exception | per-operation timeouts are applied only when 0.5 s shorter than the time left (`Budget::MARGIN`), else left unset; on Ruby <= 2.3 a deadline while TLS is being set up right after the TCP connect can leave the socket to GC |
| `Transport` | Net::HTTP (2.0-2.4) resends idempotent requests once and cannot be told not to | documented (with a deadline the resend stays inside it); tests expect 1 connection when `max_retries=` exists and 2 otherwise |
| `Response#json` | json 1.x needs `quirks_mode` for scalar documents; `allow_duplicate_key` exists on new json only | both options are always passed; unknown options are ignored |
| `LegacyPolicy::PROXY_ARGS` | `Net::HTTP.start(host, port)` passes `:ENV` as the proxy on Ruby >= 2.5 and nil before | probed once at load time: `start` is called on a `Net::HTTP` subclass whose `new` throws the argument it receives; nothing connects |
| `lib/easy_http.rb` | `cgi` is a default gem that Ruby 4.0 only ships as `cgi/escape` (requiring `cgi` warns) | `CGI_FEATURES` is a table: the whole `cgi` where `cgi/core.rb` exists on `$LOAD_PATH`, else `cgi/escape`; no version check |
| `Transport::RETRY_STALE` | Ruby < 2.5 has no `max_retries=` and Net::HTTP retries idempotent requests itself | the pool retries a stale reused connection (EOF, reset, pipe, abort, or `SSLError` when OpenSSL 3 sees a drop without close_notify) only where `max_retries=` exists, so there is never a second retry |
| `WarningProbe` (tests) | Ruby 2.4 has `Warning.warn` but `Kernel#warn` calls it only from 2.5 | the hook tests run only where a capability probe sees `Kernel#warn` reach the hook |
| `test/*` file reads | the default external encoding is US-ASCII on Ruby 2.0 to 2.4 containers | text fixtures are opened with `'r:UTF-8'` |
| `Response#text` | `String#encode` to the same encoding replaces nothing and `String#scrub` is Ruby >= 2.1 | the body is encoded through UTF-16 (`Response::PIVOTS`) with `invalid:`/`undef:` replacement |
| `Legacy` | `Net::HTTPServerException` was renamed `HTTPClientException` | the gem calls `response.error!` and never names either constant |

Note on json 1.x (Ruby 2.0 to 2.3): scalar documents such as `3` or `"x"` are only accepted with `quirks_mode: true`,
so `Response::JSON_OPTIONS` and `JSON.generate` always pass it; json 2.x ignores the option.

## Release steps

1. Update `lib/easy_http_maker/version.rb` and `docs/releases/CHANGELOG.md`.
2. Run every gate above on Ruby 4.0, then let CI pass on the whole matrix.
3. `gem build easy_http_maker.gemspec`, tag `vX.Y.Z`, `gem push` (the account must use MFA).
