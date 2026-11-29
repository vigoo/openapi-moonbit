// Contract for `vigoo/openapi_client_runtime/transport/core_async` (plan 4.5).

///|
declare pub fn CoreAsyncTransport::new(
  default_headers? : @runtime.Headers,
  proxy? : @http.Proxy,
  timeout_ms? : Int32,
) -> CoreAsyncTransport

///|
declare pub fn CoreAsyncTransport::close(self : CoreAsyncTransport) -> Unit
