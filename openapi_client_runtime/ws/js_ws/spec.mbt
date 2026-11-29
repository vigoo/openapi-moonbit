// Contract for `vigoo/openapi_client_runtime/ws/js_ws` (plan 4.8).

///|
declare pub fn JsWsDialer::new(
  default_headers? : @runtime.Headers,
  header_mode~ : JsWsHeaderMode = Reject,
  connect_timeout_ms? : Int32,
) -> JsWsDialer

///|
declare pub async fn JsWsDialer::dial_js(
  self : JsWsDialer,
  url~ : String,
  headers~ : @runtime.Headers = @runtime.Headers::new(),
  protocols~ : Array[String] = [],
) -> JsWsConn raise @ws.WsError

///|
declare pub fn JsWsConn::protocol(self : JsWsConn) -> String

///|
declare pub fn JsWsConn::url(self : JsWsConn) -> String
