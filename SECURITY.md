# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 1.x | yes |
| 0.0.1 | no (cannot be loaded as published; see the [audit](docs/research/2026-12-09-audit.md)) |

## Reporting a vulnerability

Please report privately through GitHub security advisories: open the repository's Security tab and choose
"Report a vulnerability". Do not open a public issue for security problems. Include the gem version, Ruby version and
a minimal reproduction.

## Security design

* TLS peer and host name verification is always on (`VERIFY_PEER`); there is no switch to disable it.
* Redirects are bounded, limited to http/https, never downgrade from https, and strip credential headers on the first
  cross-origin hop.
* Timeouts, an optional total deadline and a decompressed-size cap bound the resources one call can use. Without a
  deadline, response headers are bounded neither in total time nor in size. `write_timeout` needs Ruby 2.6 or later,
  and on Ruby 2.0 to 2.4 Net::HTTP itself resends an idempotent request once after a per-operation timeout or a
  cut-off response (not disableable there); with a deadline set the resend stays within it.
  A per-operation timeout is applied only when it is at least 0.5 s shorter than the time left on the deadline
  (otherwise the deadline alone bounds the phase); on Ruby 2.0 to 2.4 `open_timeout` is not applied while a deadline is
  set (Net::HTTP there may reconnect mid-call under its own connect timer), the deadline bounds connecting instead. On
  Ruby 2.3 and earlier a deadline firing while the TLS connection is being set up, right after the TCP connect, can
  leave that socket for the garbage collector. The deadline uses `Time.now`, so clock jumps shift it.
* Header names and values are validated (RFC 7230 token names; no CR, LF or NUL) identically on every Ruby version.
* URLs with user information are rejected; error messages and `inspect` omit query strings and header values.
* Responses are parsed with `create_additions: false`.
* The gem has no runtime dependencies and the client keeps no shared mutable state.
* Out of scope: destination filtering (SSRF), proxy configuration beyond Net::HTTP's environment variables.
