# Compatibility audit: 0.0.1 → 1.0.0 (2026-12-09)

**Requirement (owner):** code written for easy_http_maker 0.0.1 must keep running unchanged on 1.0 (contract CC-60).

**Method:**
- The 0.0.1 code (`git archive origin/master`) and the 1.0 facade ran the same calls inside Ruby 2.4 and 3.3 containers, against local test servers.
- The 0.0.1 code paths were then compared on Ruby 2.0 and 4.0.

**Note on the published package:** easy_http_maker 0.0.1 on RubyGems lacks `lib/easy_http/response/`, so `require 'easy_http'` fails with a LoadError. Code using 0.0.1 can only have come from a git checkout. That code is protected anyway.

**Classes:**
- AVOIDABLE: we can match 0.0.1.
- SECURITY: a deliberate fix.
- BUGFIX: it never worked in 0.0.1.

| 0.0.1 behaviour | 1.0 before phase 2 | Class | Resolution (contract) |
|---|---|---|---|
| 2xx → `JSON.parse(body) rescue nil`: non-JSON bodies gave nil | non-JSON bodies returned as a String; scalars returned as Strings | AVOIDABLE | 0.0.1's parse again (EH-86) |
| User-Agent `Ruby`, 60 s timeouts, Net::HTTP's single retry of idempotent requests, no size limit | `easy_http_maker/1.0.0`, 10/30 s, no retry, 10 MiB limit | AVOIDABLE | 0.0.1's settings for the facade; the new `Client` keeps its defaults (EH-84) |
| A URL without a scheme used `http://` | `https://`, so calls to plain-http servers failed with an SSL error | AVOIDABLE | `http://` again, with a notice (EH-83). A secure default would break every scheme-less call that worked, and 0.0.1 never used TLS. Falling back from https to http was rejected, because an attacker can force the fallback |
| `user:password@` in a URL was ignored (never sent) | `URI::InvalidURIError` | AVOIDABLE | removed and not sent, with a notice (EH-83) |
| Options that are not a Hash, odd headers, odd bodies were all ignored | `ArgumentError` | AVOIDABLE (CR/LF headers: SECURITY) | such input is dropped with a notice, never raised; CR/LF headers are never sent (EH-82) |
| Redirects kept the verb; 300 with Location was followed; at most 10 requests | POST became GET on 301–303; 300 raised; a bad Location raised `RedirectError` | AVOIDABLE | every 3xx with a Location is followed with the same method; at most 9 redirects; `RedirectError` → `URI::InvalidURIError` (EH-85, EH-87) |
| Headers were never sent, so Net::HTTP decompressed gzip itself | a caller's `Accept-Encoding` was sent, and a gzip body came back as raw bytes; GET bodies were sent | AVOIDABLE | the caller's `Accept-Encoding` and GET bodies are dropped with a notice (EH-82) |
| `EASY_HTTP.request_type(Net::HTTP::Delete, url, opts)`, the only way to DELETE; constants `Easy_http_Request`, `Send_request`, `Easy_http_Response`, `Easy_http_Execption`; `easy_http/**` require paths | removed | AVOIDABLE | restored as shims over the facade (EH-80, EH-89) |
| `Net::HTTP.start` chose the proxy: none on Ruby 2.0–2.4, the environment's from 2.5 | the environment's proxy on every Ruby | AVOIDABLE | the facade uses what `start` would use, probed at load time without a connection (EH-84) |
| Bodies were never sent, so a body holding binary or non-UTF-8 text never raised | raised `EncodingError` on Ruby 2.0–3.0; sent with a json warning on 4.0 | AVOIDABLE (found in review) | text converted to UTF-8 first; a body that still cannot be encoded is dropped with a notice, the same on every Ruby (EH-12, EH-82) |
| Headers were never sent, so header values in mixed encodings never raised | `Encoding::CompatibilityError` from Net::HTTP | AVOIDABLE (found in review) | Net::HTTP gets binary copies of the checked values (EH-30) |
| `EASY_HTTP` calls worked inside `Signal.trap` handlers (Ruby 2.4, 4.0) | `ThreadError` whenever a notice was due | AVOIDABLE (found in review) | the notice helper decides without its Mutex there (EH-81) |
| `Connection_Adapter.connect`: `limit == 0` checked per request, `limit - 1` only at a redirect, so `3.0` and `nil` worked without a redirect | `3.0` raised `ArgumentError`; `nil` raised before any request | AVOIDABLE (found in review) | 0.0.1's lazy countdown, capped at 9 redirects (EH-89) |
| `EASY_HTTP.get('ftp://…')` crashed (`NoMethodError` on 2.4, `ArgumentError` on 3.3) | `URI::InvalidURIError` | KEPT (0.0.1 also raised; no working code depends on it) | documented here |
| 0.0.1's instance methods `EASY_HTTP#params_paser`, `#body_parse` and `#header_parse` always raised `NoMethodError` (they called methods that were never defined) | removed, so they still raise `NoMethodError`, with another message | KEPT (they never worked; no code can depend on them) | documented here |
| `require 'easy_http'` also loaded `cgi` | not loaded | AVOIDABLE | loaded again: the whole library where Ruby ships it, `cgi/escape` on 4.0 (CC-63) |
| Crashes: 204 and HEAD (`ArgumentError 'invalid response'`), relative and 304 redirects, Ruby 2.0/2.1; `https://` sent in cleartext to port 443; headers and body never sent; `hello` and the Content-Type printed to stdout | fixed | BUGFIX / SECURITY | kept fixed; documented (CC-62) |

**Unchanged:**
- 4xx and 5xx raise the same Net::HTTP exception classes, through `response.raw.error!`, and `e.response.body` still works.
- Network errors are the same raw exception classes.

## Upgrade notes (README, CC-62)
- **Gemfile:** use `gem 'easy_http_maker', '~> 1.0'`. The constraint `'~> 0.0.1'` never resolves to 1.0.
- **Loading:** `Bundler.require` loads only the new API, as with 0.0.1. Keep `require 'easy_http'` (or `require: 'easy_http'` in the Gemfile) for `EASY_HTTP`.
- **Headers and bodies:** they are now sent, so check what your calls pass. URLs without a scheme still use plain http, so write `https://` where the server supports it, especially when sending credentials.
- **TLS:** `https://` verifies certificates. Use `ca_file:` with the new `Client` for private CAs.
- **Redirects:** relative redirects are followed; redirects from https to http are refused.
- **Output:** nothing is printed to stdout. Notices about dropped input go to stderr, once each. The deprecation notice appears only when Ruby's deprecation warnings are on.
