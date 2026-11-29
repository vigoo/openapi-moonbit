// Scripted `MockWsDialer` and `MockWsConn` implementing `@ws.WebSocketDialer`
// and `@ws.WsConn` for deterministic WebSocket tests without I/O (all targets).

///|
/// Snapshot of a single `WebSocketDialer::dial` invocation.
#derive(Debug)
pub(all) struct RecordedWsDial {
  url : String
  headers : @runtime.Headers
  protocols : Array[String]
}

///|
fn RecordedWsDial::clone(self : RecordedWsDial) -> RecordedWsDial {
  {
    url: self.url,
    headers: self.headers.copy(),
    protocols: self.protocols.copy(),
  }
}

///|
priv enum ScriptedWsRecv {
  Msg(@ws.WsMessage)
  Err(@ws.WsError)
}

///|
/// In-memory scripted WebSocket connection recording outbound messages and close
/// calls while yielding queued inbound frames or errors.
pub struct MockWsConn {
  priv incoming : Array[ScriptedWsRecv]
  priv mut recv_cursor : Int32
  priv send_errors : Array[@ws.WsError]
  priv mut send_err_cursor : Int32
  priv sent_msgs : Array[@ws.WsMessage]
  priv closes : Array[(UInt16, String)]
  priv mut closed : Bool
}

///|
/// Construct a scripted `MockWsConn` with optional initial inbound messages.
pub fn MockWsConn::new(incoming~ : Array[@ws.WsMessage] = []) -> MockWsConn {
  let queue : Array[ScriptedWsRecv] = []
  for msg in incoming {
    queue.push(Msg(msg))
  }
  {
    incoming: queue,
    recv_cursor: 0,
    send_errors: [],
    send_err_cursor: 0,
    sent_msgs: [],
    closes: [],
    closed: false,
  }
}

///|
pub fn MockWsConn::push_incoming(
  self : MockWsConn,
  msg : @ws.WsMessage,
) -> MockWsConn {
  self.incoming.push(Msg(msg))
  self
}

///|
pub fn MockWsConn::push_recv_error(
  self : MockWsConn,
  err : @ws.WsError,
) -> MockWsConn {
  self.incoming.push(Err(err))
  self
}

///|
pub fn MockWsConn::push_send_error(
  self : MockWsConn,
  err : @ws.WsError,
) -> MockWsConn {
  self.send_errors.push(err)
  self
}

///|
pub fn MockWsConn::sent(self : MockWsConn) -> Array[@ws.WsMessage] {
  self.sent_msgs.copy()
}

///|
pub fn MockWsConn::close_calls(self : MockWsConn) -> Array[(UInt16, String)] {
  self.closes.copy()
}

///|
pub fn MockWsConn::is_closed(self : MockWsConn) -> Bool {
  self.closed
}

///|
pub impl @ws.WsConn for MockWsConn with fn send(self, msg) {
  if self.closed {
    raise @ws.WsError::Closed(code=1000, reason="connection already closed")
  }
  if self.send_err_cursor < self.send_errors.length() {
    let err = self.send_errors[self.send_err_cursor]
    self.send_err_cursor += 1
    raise err
  }
  self.sent_msgs.push(msg)
}

///|
pub impl @ws.WsConn for MockWsConn with fn recv(self) {
  if self.closed || self.recv_cursor >= self.incoming.length() {
    self.closed = true
    return None
  }
  let next = self.incoming[self.recv_cursor]
  self.recv_cursor += 1
  match next {
    Msg(m) => Some(m)
    Err(e) => raise e
  }
}

///|
pub impl @ws.WsConn for MockWsConn with fn close(self, code~, reason~) {
  self.closes.push((code, reason))
  self.closed = true
}

///|
pub extend MockWsConn with @ws.WsConn::{send, recv, close}

///|
priv enum ScriptedWsDialOutcome {
  Connect(&@ws.WsConn)
  DialFail(@ws.WsError)
}

///|
/// In-memory scripted WebSocket dialer recording every `dial` call (URL,
/// snapshotted headers, subprotocols) and returning queued connections/errors
/// or invoking a custom handler closure.
pub struct MockWsDialer {
  priv recorded : Array[RecordedWsDial]
  priv queue : Array[ScriptedWsDialOutcome]
  priv mut cursor : Int32
  priv handler : ((String, @runtime.Headers, Array[String]) -> &@ws.WsConn raise @ws.WsError)?
}

///|
/// Create a queue-driven `MockWsDialer`. Queue connections or errors with
/// `push_conn`, `push_messages`, or `push_error`.
pub fn MockWsDialer::new() -> MockWsDialer {
  { recorded: [], queue: [], cursor: 0, handler: None, }
}

///|
/// Create a handler-driven `MockWsDialer`.
pub fn MockWsDialer::with_handler(
  handler : (String, @runtime.Headers, Array[String]) -> &@ws.WsConn raise @ws.WsError,
) -> MockWsDialer {
  { recorded: [], queue: [], cursor: 0, handler: Some(handler), }
}

///|
pub fn MockWsDialer::push_conn(
  self : MockWsDialer,
  conn : MockWsConn,
) -> MockWsDialer {
  self.queue.push(Connect(conn as &@ws.WsConn))
  self
}

///|
/// Queue a fresh `MockWsConn` pre-populated with `incoming` messages.
pub fn MockWsDialer::push_messages(
  self : MockWsDialer,
  incoming : Array[@ws.WsMessage],
) -> MockWsDialer {
  self.push_conn(MockWsConn::new(incoming~))
}

///|
pub fn MockWsDialer::push_error(
  self : MockWsDialer,
  err : @ws.WsError,
) -> MockWsDialer {
  self.queue.push(DialFail(err))
  self
}

///|
pub fn MockWsDialer::dials(self : MockWsDialer) -> Array[RecordedWsDial] {
  self.recorded.map(d => d.clone())
}

///|
pub fn MockWsDialer::last_dial(self : MockWsDialer) -> RecordedWsDial? {
  if self.recorded.is_empty() {
    None
  } else {
    Some(self.recorded[self.recorded.length() - 1].clone())
  }
}

///|
pub fn MockWsDialer::dial_count(self : MockWsDialer) -> Int32 {
  self.recorded.length()
}

///|
pub fn MockWsDialer::remaining(self : MockWsDialer) -> Int32 {
  if self.handler is Some(_) {
    0
  } else {
    self.queue.length() - self.cursor
  }
}

///|
pub fn MockWsDialer::clear(self : MockWsDialer) -> Unit {
  self.recorded.clear()
  self.queue.clear()
  self.cursor = 0
}

///|
pub impl @ws.WebSocketDialer for MockWsDialer with fn dial(
  self,
  url~,
  headers~,
  protocols~,
) {
  let snap_headers = headers.copy()
  let snap_protocols = protocols.copy()
  self.recorded.push({
    url,
    headers: snap_headers.copy(),
    protocols: snap_protocols.copy(),
  })
  match self.handler {
    Some(f) => f(url, snap_headers, snap_protocols)
    None => {
      if self.cursor >= self.queue.length() {
        raise @ws.WsError::ConnectFailed(
          "MockWsDialer: no scripted connection queued for \{url}",
        )
      }
      let next = self.queue[self.cursor]
      self.cursor += 1
      match next {
        Connect(conn) => conn
        DialFail(err) => raise err
      }
    }
  }
}

///|
pub extend MockWsDialer with @ws.WebSocketDialer::{dial}
