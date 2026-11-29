# `vigoo/openapi_client_runtime/transport/wasi_http_p3`

Async `wasi:http@0.3.0` (WASIp3) transport adapter for MoonBit WebAssembly
components built with [`golemcloud/wit-bindgen`](https://github.com/golemcloud/wit-bindgen/tree/wit-bindgen-golem-2.0)
(`wit-bindgen-golem-2.0` branch, which includes MoonBit async component-model
and `wasm-gc` fixes).

## Why a `WasiP3Client` trait?

`wit-bindgen moonbit` generates a per-component `async-core` coroutine
scheduler and `component_tasks` table driven by the component's own exported
`wasmExportAsync*` callbacks. Embedding a second copy of `async-core` inside a
library package would suspend on an unpumped scheduler.

Instead, `WasiHttpP3Transport[C]` handles URL parsing/validation, RFC 9110
header validation & default-header merging, `GET`/`HEAD` body enforcement,
saturating millisecond-to-nanosecond `request-options` timeouts, response
header/trailer assembly, and `TransportError` mapping — while delegating the
async `wasi:http/client@0.3.0.send` + `Stream`/`Future` I/O to your component's
generated bindings via `WasiP3Client` (or `WasiHttpP3Transport::from_fn`).

Because this package contains no conflicting `extern "wasm"` imports, it
compiles and tests cleanly across all targets (`wasm`, `wasm-gc`, `native`,
`js`).

## Wiring with `golemcloud/wit-bindgen` (`wit-bindgen-golem-2.0`)

1. Generate MoonBit bindings for your component world importing
   `wasi:clocks/types@0.3.0`, `wasi:http/types@0.3.0`, and
   `wasi:http/client@0.3.0`:

   ```sh
   wit-bindgen moonbit wit --project-name my_org/my_component --derive-debug --derive-eq
   ```

2. Implement `@wasi_http_p3.WasiP3Client` over your generated `@types`,
   `@client`, and `@async-core` packages:
   - Build `@types.Fields::from_list(...)` from `req.headers`.
   - When `req.body` is `Some(bytes)`, stream it via
     `@async-core.Stream::produce(sink => { let _ = sink.write_all_bytes(bytes[:]); sink.close() })`.
   - Pass `@async-core.Future::ready(Ok(None))` for request trailers to
     `@types.Request::new(fields, contents, trailers_future, options)`.
   - Call `let resp = @client.send(http_req)` (genuinely `async fn`).
   - Read status (`resp.get_status_code()`) and headers (`resp.get_headers().copy_all()`).
   - Drain the response body via `@types.Response::consume_body(resp, @async-core.Future::ready(Ok(())))`,
     looping `while body_stream.read(65536) is Some(chunk) { ... }`, then
     awaiting `trailers_future.get()` and dropping resource/stream/future handles.
   - Wrap it in `@wasi_http_p3.WasiHttpP3Transport::new(client, default_headers?, connect_timeout_ms?, first_byte_timeout_ms?, between_bytes_timeout_ms?)`
     and pass it to any generated `Client[T]`.

3. Build and run as a WASIp3 component:

   ```sh
   moon build --target wasm --release
   wasm-tools component embed wit _build/wasm/release/build/.../gen.wasm --encoding utf16 -o embed.wasm
   wasm-tools component new embed.wasm -o component.wasm
   wasmtime run -W component-model-async -S p3 -S http --invoke '...' component.wasm
   ```
