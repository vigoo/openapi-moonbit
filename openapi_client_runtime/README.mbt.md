# vigoo/openapi_client_runtime

Transport-agnostic, sans-IO runtime library for generated MoonBit OpenAPI clients. Compiles cleanly across `native`, `js`, `wasm`, and `wasm-gc`.

## Install

```sh
moon add vigoo/openapi_client_runtime
```

Import the subpackages you need in `moon.pkg`:

```text
import {
  "vigoo/openapi_client_runtime" @runtime,
  "vigoo/openapi_client_runtime/json" @rjson,
  "vigoo/openapi_client_runtime/stream",
  "vigoo/openapi_client_runtime/transport/core_async",
}
```

## Packages & Target Matrix

| Package | Targets | Purpose |
|---|---|---|
| `vigoo/openapi_client_runtime` | `native`, `js`, `wasm`, `wasm-gc` | `Request`, `Response`, `Headers` (with redacted `Debug` for sensitive headers), `TransportError`, `Transport`, `Middleware`, `MiddlewareTransport[T]`, `RetryPolicy`, `RetryMiddleware`, `RetryTransport[T]`. |
| `vigoo/openapi_client_runtime/json` | `native`, `js`, `wasm`, `wasm-gc` | Strict `JsonReader`, `ObjectBuilder`, `DateTime` (RFC 3339 UTC wrapper with `Eq`, `Compare`, `Debug`, `FromJson`, `ToJson`), Base64, lossless 64-bit integer codecs. |
| `vigoo/openapi_client_runtime/encoding` | `native`, `js`, `wasm`, `wasm-gc` | RFC 6570 path expansion (with dot-segment traversal protection), OpenAPI `QueryBuilder`, `FormUrlEncodedBuilder`, `MultipartBuilder`, header/cookie formatters. |
| `vigoo/openapi_client_runtime/stream` | `native`, `js`, `wasm`, `wasm-gc` | `ByteStream`, `StreamingResponse`, `StreamingTransport`, `StreamingMiddleware`, `StreamingMiddlewareTransport[T]`, `BufferedStreamingTransport[T]`, bounded `O(N)` `SseStream`, `NdjsonStream[T]`, `BinaryStream`. |
| `vigoo/openapi_client_runtime/oauth2` | `native`, `js`, `wasm`, `wasm-gc` | OAuth 2.0 Authorization Code + PKCE (S256), Client Credentials, and Refresh Token flows (with redacted `Debug` on secrets). |
| `vigoo/openapi_client_runtime/ws` | `native`, `js`, `wasm`, `wasm-gc` | `WebSocketDialer`, `WsConn`, `WsMessage`, `WsError`. |
| `vigoo/openapi_client_runtime/ws/core_async` | `native`, `wasm` | `CoreAsyncWsDialer` backed by `moonbitlang/core/async/websocket`. |
| `vigoo/openapi_client_runtime/ws/js_ws` | `js` | `JsWsDialer` backed by standard browser/Node/Deno/Bun `WebSocket`. |
| `vigoo/openapi_client_runtime/transport/core_async` | `native`, `js`, `wasm` | `CoreAsyncTransport` (implements both `Transport` and `StreamingTransport`). |
| `vigoo/openapi_client_runtime/transport/js_fetch` | `js` | `JsFetchTransport` (implements both `Transport` and `StreamingTransport`). |
| `vigoo/openapi_client_runtime/transport/wasi_http` | `native`, `js`, `wasm`, `wasm-gc` | `WasiHttpTransport` over WASI Preview 2 (`wasi:http@0.2`). |
| `vigoo/openapi_client_runtime/transport/wasi_http_p3` | `native`, `js`, `wasm`, `wasm-gc` | `WasiHttpP3Transport` over WASI Preview 3 (`wasi:http@0.3`). |
| `vigoo/openapi_client_runtime/testing` | `native`, `js`, `wasm`, `wasm-gc` | `MockTransport`, `MockWsDialer`, and `MockWsConn` for deterministic tests. |

## Quick Examples

Working with `Headers`, `Request`, and `RetryPolicy`:

```mbt check
///|
test "headers redaction and retry policy defaults" {
  let hdrs = @openapi_client_runtime.Headers::of([
    ("Authorization", "Bearer top-secret"),
    ("X-Request-Id", "req-42"),
  ])
  assert_eq(hdrs.get("x-request-id"), Some("req-42"))
  let policy = @openapi_client_runtime.RetryPolicy::default()
  assert_eq(policy.max_retries, 3)
  assert_eq(@openapi_client_runtime.is_idempotent_method("GET"), true)
  assert_eq(@openapi_client_runtime.is_idempotent_method("POST"), false)
  assert_eq(@openapi_client_runtime.parse_retry_after_ms("5"), Some(5000))
}
```

## Middleware & Automatic Retries

Wrap any `Transport` (or `StreamingTransport`) with `RetryTransport` or composable `MiddlewareTransport`:

```mbt nocheck
///|
async fn example_retrying_client() -> Unit {
  let base = @core_async.CoreAsyncTransport::new()
  let retrying = @runtime.RetryTransport::new(
    base,
    policy=@runtime.RetryPolicy::default(),
    sleep_ms=ms => @async.sleep(ms),
  )
  let cfg = @client.ClientConfig::new(base_url="https://api.example.com")
  let _client = @client.Client::new(retrying, cfg)
}
```

- `RetryPolicy::default()` retries only RFC 9110 idempotent methods (`GET`, `HEAD`, `PUT`, `DELETE`, `OPTIONS`, `TRACE`) on transient `TransportError::Network(_)` and `TransportError::Timeout` errors plus status codes `[408, 429, 500, 502, 503, 504]`, honoring numeric `Retry-After` headers clamped to `max_delay_ms`.
- When the inner transport also implements `@stream.StreamingTransport`, `RetryTransport[T]` automatically implements `StreamingTransport` as well—retrying only before returning a response stream and closing discarded retryable responses.
- For custom request/response interceptors (logging, tracing, auth refresh, custom headers), implement `Middleware` with `MiddlewareTransport[T]` (or `@stream.StreamingMiddleware` with `@stream.StreamingMiddlewareTransport[T]`).

## Streaming (SSE, NDJSON, Binary)

`CoreAsyncTransport` and `JsFetchTransport` implement `@stream.StreamingTransport`, enabling incremental decoding via `SseStream`, `NdjsonStream[T]`, and `BinaryStream`:

```mbt nocheck
///|
async fn example_sse(
  sse : @stream.SseStream,
) -> Unit raise @runtime.TransportError {
  defer sse.close()
  while true {
    match sse.next() {
      Some(ev) => println("\{ev.event}: \{ev.data}")
      None => break
    }
  }
}
```

## Custom Transports & WebSockets

`Transport`, `StreamingTransport`, `ByteStream`, `Middleware`, `StreamingMiddleware`, `WebSocketDialer`, and `WsConn` are all `pub(open)` traits, so platform-specific runtimes (such as custom Wasm host functions or embedded HTTP/WebSocket stacks) can plug in their own implementations directly.
