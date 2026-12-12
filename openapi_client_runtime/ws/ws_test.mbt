// Contract tests for `WsConn` and `WebSocketDialer` traits.

///|
priv struct FakeWsConn {
  sent : Array[@ws.WsMessage]
  incoming : Array[@ws.WsMessage]
  mut cursor : Int32
  mut closed_with : (UInt16, String)?
}

///|
impl @ws.WsConn for FakeWsConn with fn send(self, msg) {
  if self.closed_with is Some(_) {
    raise @ws.WsError::Io("connection closed")
  }
  self.sent.push(msg)
}

///|
impl @ws.WsConn for FakeWsConn with fn recv(self) {
  if self.cursor >= self.incoming.length() {
    None
  } else {
    let msg = self.incoming[self.cursor]
    self.cursor += 1
    Some(msg)
  }
}

///|
impl @ws.WsConn for FakeWsConn with fn close(self, code~, reason~) {
  self.closed_with = Some((code, reason))
}

///|
priv struct FakeDialer {
  mut last_url : String
  mut last_protocols : Array[String]
  conn : FakeWsConn
}

///|
impl @ws.WebSocketDialer for FakeDialer with fn dial(
  self,
  url~,
  headers~,
  protocols~,
) {
  ignore(headers)
  self.last_url = url
  self.last_protocols = protocols
  self.conn as &@ws.WsConn
}

///|
async test "ws traits dispatch through &WebSocketDialer and &WsConn" {
  let fake_conn : FakeWsConn = {
    sent: [],
    incoming: [@ws.WsMessage::Text("hello"), @ws.WsMessage::Binary(b"\x01\x02")],
    cursor: 0,
    closed_with: None,
  }
  let fake_dialer : FakeDialer = {
    last_url: "",
    last_protocols: [],
    conn: fake_conn,
  }
  let dialer : &@ws.WebSocketDialer = fake_dialer
  let conn = dialer.dial(
    url="wss://example.com/ws",
    headers=@runtime.Headers::of([("Authorization", "Bearer tok")]),
    protocols=["golem.v1"],
  )
  assert_eq(fake_dialer.last_url, "wss://example.com/ws")
  assert_eq(fake_dialer.last_protocols, ["golem.v1"])
  conn.send(@ws.WsMessage::Text("ping"))
  conn.send(@ws.WsMessage::Binary(b"\xFF"))
  assert_eq(fake_conn.sent.length(), 2)
  assert_eq(conn.recv(), Some(@ws.WsMessage::Text("hello")))
  assert_eq(conn.recv(), Some(@ws.WsMessage::Binary(b"\x01\x02")))
  assert_eq(conn.recv(), None)
  conn.close(code=1000, reason="done")
  assert_eq(fake_conn.closed_with, Some((1000, "done")))
  let res : Result[Unit, @ws.WsError] = Ok(
    conn.send(@ws.WsMessage::Text("after-close")),
  ) catch {
    e => Err(e)
  }
  assert_eq(res, Err(@ws.WsError::Io("connection closed")))
}

///|
test "WsError implements Show and to_string with human-readable messages" {
  let conn = @ws.WsError::ConnectFailed("TLS handshake failed")
  let conn_empty = @ws.WsError::ConnectFailed("")
  let proto = @ws.WsError::Protocol("bad frame opcode")
  let proto_empty = @ws.WsError::Protocol("")
  let closed = @ws.WsError::Closed(code=1006, reason="abnormal closure")
  let closed_no_reason = @ws.WsError::Closed(code=1000, reason="")
  let io = @ws.WsError::Io("broken pipe")
  let io_empty = @ws.WsError::Io("")
  let cancelled = @ws.WsError::Cancelled

  assert_eq(
    conn.to_string(),
    "WebSocket connection failed: TLS handshake failed",
  )
  assert_eq(
    "WS: \{conn}",
    "WS: WebSocket connection failed: TLS handshake failed",
  )
  assert_eq(conn_empty.to_string(), "WebSocket connection failed")

  assert_eq(proto.to_string(), "WebSocket protocol error: bad frame opcode")
  assert_eq(proto_empty.to_string(), "WebSocket protocol error")

  assert_eq(
    closed.to_string(),
    "WebSocket closed (code 1006): abnormal closure",
  )
  assert_eq(closed_no_reason.to_string(), "WebSocket closed (code 1000)")

  assert_eq(io.to_string(), "WebSocket I/O error: broken pipe")
  assert_eq(io_empty.to_string(), "WebSocket I/O error")

  assert_eq(cancelled.to_string(), "WebSocket operation cancelled")
  assert_eq("WS: \{cancelled}", "WS: WebSocket operation cancelled")
}
