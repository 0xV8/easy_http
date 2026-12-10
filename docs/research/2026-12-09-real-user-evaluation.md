# Real-user evaluation (2026-12-09)

The built gem `easy_http_maker-1.0.0.gem`, from commit `6f81152`, was installed the way a user installs it: with `gem install --local`, into the system Ruby 4.0.7 and into Ruby 2.0.0-p648 (Docker). It was then used from a directory outside the repository, following the README.

The tests ran against real public endpoints, with about 55 requests in total:
- example.com;
- github.com and api.github.com;
- httpbin.org and postman-echo.com;
- badssl.com, for certificate failures.

Every script checked that the gem was loaded from its installed path.

| Scenario | Result |
|---|---|
| GET `https://example.com`: `status`, `header`, `body` | PASS |
| `http://github.com` follows the redirect to https; `max_redirects: 0` returns the 301 | PASS |
| `json`, `query:`, `raise_for_status!` against api.github.com | PASS |
| POST with `json:`, `form:` and `body:`; PUT, PATCH, DELETE, HEAD and OPTIONS; module helpers; a Content-Type override wins | PASS |
| `query:` and `headers:`, including client-level headers | PASS |
| 404 returns a Response; 500 → `ServerError` with `raise_for_status!` | PASS |
| `TooManyRedirects`; an https → http redirect refused with `RedirectError` | PASS |
| `read_timeout: 1` against a 3 s delay → `TimeoutError`; `deadline: 2` against a 5 s delay → "deadline exceeded" after 2.01 s | PASS |
| gzip decoded; `max_response_bytes` → `ResponseTooLarge`; the default cap and `nil` | PASS |
| Argument and URL checks; `ParseError` on a non-JSON body | PASS |
| No secret or query string in `inspect` or messages; a self-signed certificate → `ConnectionError` "certificate verify failed" | PASS |
| Legacy `require 'easy_http'` with `EASY_HTTP.get/post/put/patch` | PASS |
| Ruby 2.0.0-p648: https and http GET, POST with json, deadline, legacy | PASS |

**Verdict:** the gem works as documented on Ruby 4.0.7 and 2.0. The usability gaps below are fixed in phase 2 (see the contract):
- **`body` encoding:** `body` is raw bytes (ASCII-8BIT) and there was no text accessor (EH-65).
- **Timeout messages:** they repeated `Net::ReadTimeout with #<TCPSocket:(closed)>` (EH-72).
- **README gaps** (CC-54):
  - nothing said that Net::HTTP removes `Content-Encoding` after decompressing;
  - nothing said to use `#original` on Ruby 2.0, where `Exception#cause` does not exist.
