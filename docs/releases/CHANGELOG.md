# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Audit IDs refer to
[`docs/research/2026-12-09-audit.md`](../research/2026-12-09-audit.md).

## [1.0.0] - 2026-12-09

Complete rewrite. Supports MRI Ruby 2.0 to 4.0, has no runtime dependencies and ships with 100% line and branch
coverage.

### Security
- TLS is now used for https URLs, with certificate and host name verification (EH-A2).
- Redirects are bounded and never downgrade; credentials are stripped on cross-origin hops (EH-A3).
- Timeouts, a total deadline and a response size limit (EH-A4); header injection is blocked on every Ruby (EH-A6).
- Shared class-level URL state removed (EH-A5); a body shorter than its Content-Length is an error.

### Added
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
- https URLs now use TLS with certificate and host name verification; schemeless URLs in the facade default to
  `https://` (EH-A2).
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
