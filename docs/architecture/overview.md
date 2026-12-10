# Architecture overview

## Components

| File | Responsibility |
|---|---|
| `lib/easy_http_maker.rb` | entry point; module helpers that delegate to a default `Client` |
| `lib/easy_http_maker/client.rb` | `Client` (configuration, redirect loop) |
| `lib/easy_http_maker/{headers,target,budget,transport,pool,policy}.rb` | internal (`private_constant`): `Headers` (validation, merging), `Target` (URL rules), `Budget` (deadline), `Transport` (one exchange over one connection), `Pool` (idle keep-alive connections), `Policy` / `LegacyPolicy` (the client profiles) |
| `lib/easy_http_maker/response.rb` | `Response` value object, JSON parsing, `raise_for_status!` |
| `lib/easy_http_maker/errors.rb` | error hierarchy |
| `lib/easy_http_maker/deprecation.rb` | once-per-process deprecation and NOTICE lines through `Kernel#warn` |
| `lib/easy_http_maker/legacy.rb`, `legacy_session.rb`, `legacy_statuses.rb`, `lib/easy_http.rb`, `lib/easy_http/**` | deprecated `EASY_HTTP` facade and the other 0.0.1 names (shims), their compat entry point and the old require paths |

Layers: legacy facade -> `Client` -> `Transport` -> `Net::HTTP`. Each layer only knows the one below it.

## Request flow

1. `Client#request` validates the method, parses and validates the URL (`Target`), appends the query, builds the
   payload and merged headers (`Headers`), and starts a `Budget`.
2. The redirect loop asks `Transport#exchange` for one hop: a `Net::HTTP` connection with TLS verification (the CA
   store is built once per client), timeouts capped by the remaining budget and `max_retries = 0`. With
   `keep_alive: true` the connection comes from the `Pool` (idle, same origin, used within 2 s) and goes back only
   after a completely read, reusable response; a stale one is retried once on a new connection where allowed.
3. The body is streamed with `read_body` into a per-response buffer; the size limit and deadline are checked on each
   chunk; truncated bodies are rejected.
4. The `Response` is returned, or for 301/302/303/307/308 with a Location header the next hop is computed: location
   resolved and re-validated, https downgrade refused, credential headers dropped on the first cross-origin hop,
   method and body adjusted. More hops than `max_redirects` raise `TooManyRedirects`.
5. Low-level errors are wrapped in `ConnectionError` / `TimeoutError` with the original attached.

## Decisions

* One connection per hop unless `keep_alive: true`. The pool is the only mutable state of a `Client`; its Mutex guards
  only the idle table and is never held during I/O, and entries are keyed by process id so a fork never touches the
  parent's sockets.
* No option disables TLS verification; private CAs are supported via `ca_file` / `ca_path`.
* Version differences are data (`Transport::SETTERS`) rather than version `if`s, so the code path is the same on
  every Ruby and each difference is listed in CONTRIBUTING.md.
* Internal helpers have their own files and are private constants, so only `Client`, `Response`, the errors and the module helpers are public API.
* The legacy facade is a thin translation layer over `Client` built with `LegacyPolicy` (0.0.1's timeouts, retry,
  user agent, proxy and redirect rules); it keeps 0.0.1 return values, exception classes and constants. It never uses
  keep-alive.
