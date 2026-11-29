// Contract for `vigoo/openapi_client_runtime/transport/wasi_http_p3`.
//
// Async `wasi:http@0.3.0` (WASIp3) transport adapter for components built with
// `golemcloud/wit-bindgen` (`wit-bindgen-golem-2.0`).
//
// Because `wit-bindgen` generates a per-component `async-core` coroutine
// scheduler driven by the component's exported `wasmExportAsync*` callbacks,
// components implement `WasiP3Client` (or pass an async closure to
// `WasiHttpP3Transport::from_fn`) calling their generated
// `interface/wasi/http/client.send`, `interface/wasi/http/types`, and
// `async-core` `Stream`/`Future` primitives.

///|
declare pub fn[C] WasiHttpP3Transport::new(
  client : C,
  default_headers? : @runtime.Headers,
  connect_timeout_ms? : UInt64,
  first_byte_timeout_ms? : UInt64,
  between_bytes_timeout_ms? : UInt64,
) -> WasiHttpP3Transport[C]

///|
declare pub fn WasiHttpP3Transport::from_fn(
  send : async (WasiP3Request) -> WasiP3Response raise WasiP3Error,
  default_headers? : @runtime.Headers,
  connect_timeout_ms? : UInt64,
  first_byte_timeout_ms? : UInt64,
  between_bytes_timeout_ms? : UInt64,
) -> WasiHttpP3Transport[WasiP3ClientFn]

///|
declare pub fn parse_wasi_p3_method(
  raw : String,
) -> WasiP3Method raise @runtime.TransportError

///|
declare pub fn parse_wasi_p3_url(
  url : String,
) -> (WasiP3Scheme, String, String) raise @runtime.TransportError
