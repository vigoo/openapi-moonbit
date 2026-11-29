// Contract for `vigoo/openapi_client_runtime/transport/js_fetch` (plan 4.6).

///|
declare pub fn JsFetchTransport::new(
  default_headers? : @runtime.Headers,
  credentials? : String,
  redirect? : String,
  timeout_ms? : Int32,
) -> JsFetchTransport
