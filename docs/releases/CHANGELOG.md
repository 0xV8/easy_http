# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). IDs such as
`EH-A2` (a finding in 0.0.1) and `EH-46` or `CC-63` (a requirement) also appear in comments and test names.

## [1.0.0] - 2026-12-09

Complete rewrite. Supports MRI Ruby 2.0 to 4.0, has no runtime dependencies and ships with 100% line and branch
coverage.

### Security
- TLS is now used for https URLs, with certificate and host name verification (EH-A2).
- Redirects are bounded and never downgrade; credentials are stripped on cross-origin hops (EH-A3).
- Timeouts, a total deadline and a response size limit (EH-A4); header injection is blocked on every Ruby (EH-A6).
- Shared class-level URL state removed (EH-A5); a body shorter than its Content-Length is an error.

### Added
- `Client.new(keep_alive: true)`: an opt-in per-origin pool of idle connections (at most 4, 2 second idle limit) with a
  retry of idempotent requests on stale connections, fork safety and `Client#close` (EH-47).
- `Response#text`: the body as UTF-8, converted from the Content-Type charset (EH-65).
- `ca_file` / `ca_path` are read once into one certificate store when the client is built; unreadable ones raise
  `ArgumentError` (EH-46).
- The 0.0.1 names are back as shims: `Easy_http_Request`, `Send_request`, `Easy_http_Response`,
  `Easy_http_Execption`, `EASY_HTTP.request_type`, `#body_parser` and the `easy_http/**` require paths; `require
  'easy_http'` loads `cgi` again (EH-80, EH-89, CC-63).
- `EasyHttpMaker::Client` with GET, HEAD, POST, PUT, PATCH, DELETE and OPTIONS; `json:`, `form:` and `body:` payloads;
  `query:` and per-request headers (EH-A9, EH-A13).
- `EasyHttpMaker::Response` with status, headers, body, `json` and `raise_for_status!` (EH-A10).
- Error hierarchy under `EasyHttpMaker::Error`.
- Open, read and write timeouts, a total `deadline` and a response size limit (EH-A4).
- Redirect handling with relative Location support, hop limit, https downgrade refusal, credential stripping and
  method/body rules (EH-A3, EH-A11).
- Header validation identical on every Ruby (EH-A6).

### Changed
- `require 'easy_http_maker'` is the primary entry point; `require 'easy_http'` loads the deprecated `EASY_HTTP`
  facade, which prints a deprecation notice once (EH-A8, EH-A14).
- https URLs now use TLS with certificate and host name verification (EH-A2). Schemeless URLs in the facade still use
  `http://`, with a notice (EH-83).
- The `EASY_HTTP` facade runs with 0.0.1's settings (60 second timeouts, no size limit, `User-Agent: Ruby`, Net::HTTP's
  retry, every 3xx with a Location followed up to 9 times, the proxy `Net::HTTP.start` chooses). A 2xx response is
  `JSON.parse(body)` or `nil`; input 0.0.1 accepted is never raised on, it is dropped with a notice on stderr
  (EH-81 to EH-87).
- The `EASY_HTTP` facade now sends the `headers:` and `body:` options, which 0.0.1 ignored (EH-82).
- Every String in a JSON body (the Client's `json:` and the facade's Hash or Array body) is converted to UTF-8 first;
  a value that cannot be converted, or nests deeper than 100 levels, raises `ArgumentError` in the Client and is
  dropped with a notice in the facade (EH-12). Numbers, Symbols and other objects are written by json itself.
- Header values go out as their exact bytes, so values in different encodings can be sent together (EH-30).
- A proxy refusing CONNECT (`Net::ProtocolError`) is a `ConnectionError`; `inspect` of every internal object hides
  secrets; `request_type` takes any `Net::HTTPRequest` class (EH-44, EH-71, EH-80).
- Wrapped error messages read `GET https://host/path failed: ClassName: message` (EH-72).
- 4xx and 5xx responses in the facade raise the Net::HTTP error class of the running Ruby, without referencing
  deprecated constants (EH-A12, EH-A14).
- The URL is no longer stored in shared class-level state (EH-A5).

### Removed
- Stdout debug output (EH-A7), the unused and misspelled helper classes and top-level constants (EH-A13, EH-A14),
  the `cgi` require.

### Fixed
- The published 0.0.1 gem could not be loaded because files were missing from the package; the gemspec is back in
  the repository and a package smoke test runs in CI (EH-A1).
- README corrected (EH-A15).

## [0.0.1] - 2017-09-29

- Initial release: `EASY_HTTP.get/post/put/patch` over Net::HTTP.
