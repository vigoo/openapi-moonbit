// `CoreAsyncWsDialer` and `CoreAsyncWsConn` over
// `moonbitlang/core/async/websocket` (plan 4.8).

///|
/// WebSocket dialer backed by `moonbitlang/core/async/websocket`.
pub struct CoreAsyncWsDialer {
  priv default_headers : @runtime.Headers
  priv proxy : @http.Proxy?
}

///|
pub fn CoreAsyncWsDialer::new(
  default_headers? : @runtime.Headers,
  proxy? : @http.Proxy,
) -> CoreAsyncWsDialer {
  let headers = match default_headers {
    Some(h) => h.copy()
    None => @runtime.Headers::new()
  }
  { default_headers: headers, proxy, }
}

///|
/// Open WebSocket connection backed by `@websocket.Conn`.
pub struct CoreAsyncWsConn {
  priv conn : @websocket.Conn
  priv mut socket_closed : Bool
  priv mut peer_closed : Bool
}

///|
fn CoreAsyncWsConn::release_socket(self : CoreAsyncWsConn) -> Unit {
  if !self.socket_closed {
    self.socket_closed = true
    self.conn.close()
  }
}

///|
/// Validate WebSocket URL per RFC 6455 §3 (`ws://` or `wss://`, valid
/// authority, and no `#fragment`).
fn validate_ws_url(url : String) -> String raise @ws.WsError {
  match @runtime.split_absolute_url(url) {
    Some((scheme, authority, path_with_query, has_fragment)) => {
      if scheme != "ws" && scheme != "wss" {
        raise @ws.WsError::ConnectFailed(
          "unsupported WebSocket scheme '\{scheme}' (expected ws or wss)",
        )
      }
      if has_fragment {
        raise @ws.WsError::ConnectFailed(
          "WebSocket URL must not contain a '#fragment': \{url}",
        )
      }
      "\{scheme}://\{authority}\{path_with_query}"
    }
    None => raise @ws.WsError::ConnectFailed("invalid WebSocket URL: \{url}")
  }
}

///|
fn is_reserved_ws_header(lower : String) -> Bool {
  lower == "host" ||
  lower == "connection" ||
  lower == "upgrade" ||
  lower == "sec-websocket-key" ||
  lower == "sec-websocket-version" ||
  lower == "sec-websocket-accept" ||
  lower == "sec-websocket-protocol"
}

///|
fn build_ws_headers(
  defaults : @runtime.Headers,
  headers : @runtime.Headers,
  protocols : Array[String],
) -> @http.Headers raise @ws.WsError {
  let out : @http.Headers = Map([])
  let add_entry = (name : String, value : String) => {
    if !@runtime.is_valid_http_token(name) {
      raise @ws.WsError::ConnectFailed("invalid WebSocket header name: \{name}")
    }
    if !@runtime.is_valid_header_value(value) {
      raise @ws.WsError::ConnectFailed(
        "invalid WebSocket header value for '\{name}'",
      )
    }
    let lower = name.to_lower()
    if is_reserved_ws_header(lower) {
      return
    }
    let key = @http.CaseInsensitiveString(name)
    match out.get(key) {
      None => out[key] = value
      Some(existing) => {
        let sep = if lower == "cookie" { "; " } else { ", " }
        out[key] = existing + sep + value
      }
    }
  }
  for pair in defaults.entries() {
    if !headers.contains(pair.0) {
      add_entry(pair.0, pair.1)
    }
  }
  for pair in headers.entries() {
    add_entry(pair.0, pair.1)
  }
  if !protocols.is_empty() {
    let seen : Map[String, Unit] = Map([])
    for proto in protocols {
      if !@runtime.is_valid_http_token(proto) {
        raise @ws.WsError::ConnectFailed(
          "invalid WebSocket subprotocol token: '\{proto}'",
        )
      }
      if seen.contains(proto) {
        raise @ws.WsError::ConnectFailed(
          "duplicate WebSocket subprotocol: '\{proto}'",
        )
      }
      seen[proto] = ()
    }
    let proto_value = protocols.join(", ")
    out[@http.CaseInsensitiveString("Sec-WebSocket-Protocol")] = proto_value
  }
  out
}

///|
fn close_code_to_u16(code : @websocket.CloseCode) -> UInt16 {
  match code {
    @websocket.CloseCode::Normal => 1000
    @websocket.CloseCode::GoingAway => 1001
    @websocket.CloseCode::ProtocolError => 1002
    @websocket.CloseCode::UnsupportedData => 1003
    @websocket.CloseCode::Abnormal => 1006
    @websocket.CloseCode::InvalidFramePayload => 1007
    @websocket.CloseCode::PolicyViolation => 1008
    @websocket.CloseCode::MessageTooBig => 1009
    @websocket.CloseCode::MissingExtension => 1010
    @websocket.CloseCode::InternalError => 1011
    @websocket.CloseCode::Other(raw) => raw
  }
}

///|
/// Validate RFC 6455 §7.4.1 wire-sendable close status codes (1000..=1003,
/// 1007..=1014, or 3000..=4999; excludes 1004/1005/1006/1015 and unassigned
/// 1016..=2999).
fn is_valid_wire_close_code(code : UInt16) -> Bool {
  (code >= 1000 && code <= 1003) ||
  (code >= 1007 && code <= 1014) ||
  (code >= 3000 && code <= 4999)
}

///|
fn u16_to_close_code(code : UInt16) -> @websocket.CloseCode {
  match code {
    1000 => @websocket.CloseCode::Normal
    1001 => @websocket.CloseCode::GoingAway
    1002 => @websocket.CloseCode::ProtocolError
    1003 => @websocket.CloseCode::UnsupportedData
    1007 => @websocket.CloseCode::InvalidFramePayload
    1008 => @websocket.CloseCode::PolicyViolation
    1009 => @websocket.CloseCode::MessageTooBig
    1010 => @websocket.CloseCode::MissingExtension
    1011 => @websocket.CloseCode::InternalError
    raw => @websocket.CloseCode::Other(raw)
  }
}

///|
pub impl @ws.WebSocketDialer for CoreAsyncWsDialer with fn dial(
  self,
  url~,
  headers~,
  protocols~,
) {
  let normalized = validate_ws_url(url)
  let ws_headers = build_ws_headers(self.default_headers, headers, protocols)
  let conn = @websocket.Conn::connect(
    normalized,
    headers=ws_headers,
    proxy?=self.proxy,
  ) catch {
    @websocket.WebSocketError::InvalidHandshake(msg) =>
      raise @ws.WsError::ConnectFailed("invalid WebSocket handshake: \{msg}")
    @websocket.WebSocketError::HandshakeRejected(msg, resp) =>
      raise @ws.WsError::ConnectFailed(
        "WebSocket handshake rejected (\{resp.code} \{resp.reason}): \{msg}",
      )
    @websocket.WebSocketError::ProtocolError(msg) =>
      raise @ws.WsError::Protocol(msg)
    @websocket.WebSocketError::ConnectionClosed(code, reason) =>
      raise @ws.WsError::Closed(
        code=close_code_to_u16(code),
        reason=reason.unwrap_or(""),
      )
    err =>
      if @async.is_being_cancelled() {
        raise @ws.WsError::Cancelled
      } else {
        raise @ws.WsError::ConnectFailed(err.to_string())
      }
  }
  ({ conn, socket_closed: false, peer_closed: false, } : CoreAsyncWsConn)
  as &@ws.WsConn
}

///|
pub extend CoreAsyncWsDialer with @ws.WebSocketDialer::{dial}

///|
pub impl @ws.WsConn for CoreAsyncWsConn with fn send(self, msg) {
  if self.socket_closed || self.peer_closed {
    raise @ws.WsError::Io("WebSocket connection already closed")
  }
  try {
    match msg {
      @ws.WsMessage::Text(text) => self.conn.send_text(text)
      @ws.WsMessage::Binary(bytes) => self.conn.send_binary(bytes)
    }
  } catch {
    @websocket.WebSocketError::ConnectionClosed(code, reason) => {
      self.peer_closed = true
      self.release_socket()
      raise @ws.WsError::Closed(
        code=close_code_to_u16(code),
        reason=reason.unwrap_or(""),
      )
    }
    @websocket.WebSocketError::ProtocolError(msg) =>
      raise @ws.WsError::Protocol(msg)
    err =>
      if @async.is_being_cancelled() {
        raise @ws.WsError::Cancelled
      } else {
        raise @ws.WsError::Io(err.to_string())
      }
  }
}

///|
pub impl @ws.WsConn for CoreAsyncWsConn with fn recv(self) {
  if self.socket_closed || self.peer_closed {
    return None
  }
  try {
    let msg = self.conn.recv()
    let raw = msg.read_all()
    match msg.kind {
      @websocket.MessageKind::Text => {
        let text = @runtime.utf8_decode_strict(raw) catch {
          _ => {
            // RFC 6455 §8.1: fail the WebSocket connection with 1007 on invalid UTF-8.
            self.peer_closed = true
            self.conn.send_close(
              code=@websocket.CloseCode::InvalidFramePayload,
              reason="invalid UTF-8",
            ) catch {
              _ => ()
            }
            self.release_socket()
            raise @ws.WsError::Protocol(
              "received WebSocket text frame with invalid UTF-8",
            )
          }
        }
        Some(@ws.WsMessage::Text(text))
      }
      @websocket.MessageKind::Binary => Some(@ws.WsMessage::Binary(raw))
    }
  } catch {
    @ws.WsError::Protocol(msg) => raise @ws.WsError::Protocol(msg)
    @websocket.WebSocketError::ConnectionClosed(@websocket.CloseCode::Normal, _) => {
      self.peer_closed = true
      self.release_socket()
      None
    }
    @websocket.WebSocketError::ConnectionClosed(code, reason) => {
      self.peer_closed = true
      self.release_socket()
      raise @ws.WsError::Closed(
        code=close_code_to_u16(code),
        reason=reason.unwrap_or(""),
      )
    }
    @websocket.WebSocketError::ProtocolError(msg) =>
      raise @ws.WsError::Protocol(msg)
    err =>
      if @async.is_being_cancelled() {
        raise @ws.WsError::Cancelled
      } else {
        raise @ws.WsError::Io(err.to_string())
      }
  }
}

///|
pub impl @ws.WsConn for CoreAsyncWsConn with fn close(self, code~, reason~) {
  if self.socket_closed {
    return
  }
  // Validate arguments BEFORE releasing the live socket so invalid close calls
  // do not abruptly tear down an active connection.
  if !is_valid_wire_close_code(code) {
    raise @ws.WsError::Protocol("invalid RFC 6455 wire close code: \{code}")
  }
  if @runtime.utf8_encode(reason).length() > 123 {
    raise @ws.WsError::Protocol(
      "WebSocket close reason exceeds 123 UTF-8 bytes",
    )
  }
  defer self.release_socket()
  if self.peer_closed {
    return
  }
  self.peer_closed = true
  self.conn.send_close(code=u16_to_close_code(code), reason~) catch {
    @websocket.WebSocketError::ConnectionClosed(_, _) => ()
    err =>
      if @async.is_being_cancelled() {
        raise @ws.WsError::Cancelled
      } else {
        raise @ws.WsError::Io(err.to_string())
      }
  }
}

///|
pub extend CoreAsyncWsConn with @ws.WsConn::{send, recv, close}
