// Contract for `vigoo/openapi_client_runtime/ws/core_async` (plan 4.8).

///|
declare pub fn CoreAsyncWsDialer::new(
  default_headers? : @runtime.Headers,
  proxy? : @http.Proxy,
) -> CoreAsyncWsDialer
