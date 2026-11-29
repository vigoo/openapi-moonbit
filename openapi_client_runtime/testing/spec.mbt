// Contract for `openapi_client_runtime/testing`.

///|
declare pub fn MockTransport::new() -> MockTransport

///|
declare pub fn MockTransport::with_handler(
  handler : (@runtime.Request) -> @runtime.Response raise @runtime.TransportError,
) -> MockTransport

///|
declare pub fn MockTransport::push_response(
  self : MockTransport,
  response : @runtime.Response,
) -> MockTransport

///|
declare pub fn MockTransport::push_json(
  self : MockTransport,
  status? : Int32,
  json~ : @cjson.Json,
  headers? : Array[(String, String)],
) -> MockTransport

///|
declare pub fn MockTransport::push_stream(
  self : MockTransport,
  status~ : Int32 = 200,
  headers~ : Array[(String, String)] = [],
  chunks~ : Array[Bytes],
) -> MockTransport

///|
declare pub fn MockTransport::push_error(
  self : MockTransport,
  err : @runtime.TransportError,
) -> MockTransport

///|
declare pub fn MockTransport::requests(
  self : MockTransport,
) -> Array[@runtime.Request]

///|
declare pub fn MockTransport::last_request(
  self : MockTransport,
) -> @runtime.Request?

///|
declare pub fn MockTransport::request_count(self : MockTransport) -> Int32

///|
declare pub fn MockTransport::remaining(self : MockTransport) -> Int32

///|
declare pub fn MockTransport::clear(self : MockTransport) -> Unit

///|
declare pub fn MockWsConn::new(incoming? : Array[@ws.WsMessage]) -> MockWsConn

///|
declare pub fn MockWsConn::push_incoming(
  self : MockWsConn,
  msg : @ws.WsMessage,
) -> MockWsConn

///|
declare pub fn MockWsConn::push_recv_error(
  self : MockWsConn,
  err : @ws.WsError,
) -> MockWsConn

///|
declare pub fn MockWsConn::push_send_error(
  self : MockWsConn,
  err : @ws.WsError,
) -> MockWsConn

///|
declare pub fn MockWsConn::sent(self : MockWsConn) -> Array[@ws.WsMessage]

///|
declare pub fn MockWsConn::close_calls(
  self : MockWsConn,
) -> Array[(UInt16, String)]

///|
declare pub fn MockWsConn::is_closed(self : MockWsConn) -> Bool

///|
declare pub fn MockWsDialer::new() -> MockWsDialer

///|
declare pub fn MockWsDialer::with_handler(
  handler : (String, @runtime.Headers, Array[String]) -> &@ws.WsConn raise @ws.WsError,
) -> MockWsDialer

///|
declare pub fn MockWsDialer::push_conn(
  self : MockWsDialer,
  conn : MockWsConn,
) -> MockWsDialer

///|
declare pub fn MockWsDialer::push_messages(
  self : MockWsDialer,
  incoming : Array[@ws.WsMessage],
) -> MockWsDialer

///|
declare pub fn MockWsDialer::push_error(
  self : MockWsDialer,
  err : @ws.WsError,
) -> MockWsDialer

///|
declare pub fn MockWsDialer::dials(self : MockWsDialer) -> Array[RecordedWsDial]

///|
declare pub fn MockWsDialer::last_dial(self : MockWsDialer) -> RecordedWsDial?

///|
declare pub fn MockWsDialer::dial_count(self : MockWsDialer) -> Int32

///|
declare pub fn MockWsDialer::remaining(self : MockWsDialer) -> Int32

///|
declare pub fn MockWsDialer::clear(self : MockWsDialer) -> Unit
