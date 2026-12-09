# Architecture overview

## Components

| File | Responsibility |
|---|---|
| `lib/easy_http_maker.rb` | entry point; module helpers that delegate to a default `Client` |
| `lib/easy_http_maker/client.rb` | `Client` (configuration, redirect loop) |
| `lib/easy_http_maker/{headers,target,budget,transport}.rb` | internal (`private_constant`): `Headers` (validation, merging), `Target` (URL rules), `Budget` (deadline), `Transport` (one exchange over one connection) |
| `lib/easy_http_maker/response.rb` | `Response` value object, JSON parsing, `raise_for_status!` |
| `lib/easy_http_maker/errors.rb` | error hierarchy |
| `lib/easy_http_maker/deprecation.rb` | once-per-process stderr notice |
| `lib/easy_http_maker/legacy.rb`, `lib/easy_http.rb` | deprecated `EASY_HTTP` facade and its compat entry point |

Layers: legacy facade -> `Client` -> `Transport` -> `Net::HTTP`. Each layer only knows the one below it.

## Request flow

1. `Client#request` validates the method, parses and validates the URL (`Target`), appends the query, builds the
   payload and merged headers (`Headers`), and starts a `Budget`.
2. The redirect loop asks `Transport#exchange` for one hop: a fresh `Net::HTTP` connection with TLS verification,
   timeouts capped by the remaining budget and `max_retries = 0`.
3. The body is streamed with `read_body` into a per-response buffer; the size limit and deadline are checked on each
   chunk; truncated bodies are rejected.
4. The `Response` is returned, or for 301/302/303/307/308 with a Location header the next hop is computed: location
   resolved and re-validated, https downgrade refused, credential headers dropped on the first cross-origin hop,
   method and body adjusted. More hops than `max_redirects` raise `TooManyRedirects`.
5. Low-level errors are wrapped in `ConnectionError` / `TimeoutError` with the original attached.

## Decisions

* One connection per hop, no pooling: keeps the client stateless, immutable and trivially thread-safe.
* No option disables TLS verification; private CAs are supported via `ca_file` / `ca_path`.
* Version differences are data (`Transport::SETTERS`) rather than version `if`s, so the code path is the same on
  every Ruby and each difference is listed in CONTRIBUTING.md.
* Internal helpers have their own files and are private constants, so only `Client`, `Response`, the errors and the module helpers are public API.
* The legacy facade is a thin translation layer over `Client`; it keeps 0.0.1 return values and exception classes.
