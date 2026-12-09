# Performance baseline (2026-12-09)

**Setup:** Ruby 4.0.7, against local test servers running in a separate process, so only client-side cost is counted. Numbers are medians of 3 runs.
**Caveat:** the host load average was 10 to 16, so wall times are noisy; CPU time and allocation counts are reliable.

## Per request (wall µs / CPU µs / objects)

| Scenario | easy_http_maker | raw Net::HTTP, one-shot | raw Net::HTTP, persistent | gem overhead over one-shot (CPU µs / objects) |
|---|---|---|---|---|
| HTTP GET, small JSON | 4440 / 1017 / 230 | 3339 / 714 / 176 | 433 / 226 / 135 | +303 / +54 |
| HTTPS GET, small JSON | 19337 / 4328 / 306 | 17998 / 3927 / 252 | 1015 / 301 / 140 | +401 / +54 |
| GET 1 MiB | 13448 / 3533 / 297 | 7807 / 2643 / 243 | 4907 / 2054 / 201 | +890 / +54 |
| POST `json:` | 4131 / 1067 / 272 | 3409 / 742 / 217 | 777 / 350 / 176 | +324 / +55 |
| with `deadline:` | 5627 / 1153 / 241 | 5631 / 1026 / 186 (raw with Timeout) | 1677 / 465 / 144 | +127 / +55 |
| 2-hop redirect | 16722 / 3300 / 726 | 13003 / 2548 / 527 | 2196 / 785 / 393 | +753 / +199 |
| legacy `EASY_HTTP.get` | 5016 / 1009 / 259 | 4491 / 790 / 176 | 518 / 245 / 135 | +219 / +83 |

- **The gem's own cost** is about 55 objects and 0.2–0.4 ms of CPU per hop. Its code is only 1–5% of CPU; the rest is sockets, TLS and Net::HTTP.
- **Connection setup is what costs:** a persistent connection needs 3.4× less CPU for HTTP and 13× less for HTTPS.

## Where the time goes
- **TLS handshake:** 52% of HTTPS CPU.
- **`URI.parse`:** about 6% of CPU.
- **Building the Net::HTTP object and the request:** about 5% each.
- **`read_body`:** about 4%.
- **The deadline guard (`Timeout.timeout`):** 6.5 µs and 8 objects per request, but only when `deadline:` is set.
- **Allocations:** header capitalisation inside Net::HTTP allocates the most, 29 objects per GET.

## Decisions (phase 2)
- **Opt-in `keep_alive: true`** (EH-47): a per-origin connection pool, with stale-connection handling, fork safety and `Client#close`. The default stays one connection per request, so existing behaviour is unchanged.
- **The CA store is built once** when `ca_file` or `ca_path` is given (EH-46). That saves about 0.4 ms of CPU per HTTPS connection with a one-certificate file, and more with a bundle.
- **Not done:**
  - removing the deadline guard, because it would break the hard total deadline against slow or trickling servers;
  - micro-optimisations under 1% each: a single `URI.parse`, avoiding `URI.join`, a single `Accept-Encoding`.

## After
To be added with the phase-2 change (CC-70), using the scripts in `bench/`.
