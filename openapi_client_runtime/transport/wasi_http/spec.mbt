// Contract for `vigoo/openapi_client_runtime/transport/wasi_http` (plan 4.7).

///|
declare pub fn[H] WasiHttpTransport::new(
  handler : H,
  default_headers? : @runtime.Headers,
  connect_timeout_ms? : UInt64,
  first_byte_timeout_ms? : UInt64,
  between_bytes_timeout_ms? : UInt64,
) -> WasiHttpTransport[H]

///|
declare pub fn parse_wasi_method(
  raw : String,
) -> WasiMethod raise @runtime.TransportError

///|
declare pub fn parse_wasi_url(
  url : String,
) -> (WasiScheme, String, String) raise @runtime.TransportError

///|
declare pub fn[H : WasiOutgoingHandler] WasiHttpTransport::send_sync(
  self : WasiHttpTransport[H],
  req : @runtime.Request,
) -> @runtime.Response raise @runtime.TransportError
