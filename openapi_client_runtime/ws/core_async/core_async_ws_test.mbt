// Cross-target (native + wasm) validation tests for `CoreAsyncWsDialer`.

///|
async test "CoreAsyncWsDialer rejects invalid URLs without aborting" {
  let dialer = @core_async.CoreAsyncWsDialer::new()
  let bad_urls = [
    "", "example.com/ws", "http://example.com/ws", "https://example.com/ws", "ws://",
    "wss:///path", "ws://:8080/ws", "ws://[]:8080/ws", "ws://example.com/ws#fragment-forbidden",
    "ws://example.com/has space",
  ]
  for url in bad_urls {
    let res : Result[&@ws.WsConn, @ws.WsError] = Ok(
      dialer.dial(url~, headers=@runtime.Headers::new(), protocols=[]),
    ) catch {
      e => Err(e)
    }
    guard res is Err(@ws.WsError::ConnectFailed(_)) else {
      fail("expected ConnectFailed for '\{url}'")
    }
  }
  let bad_hdr : Result[&@ws.WsConn, @ws.WsError] = Ok(
    dialer.dial(
      url="ws://127.0.0.1:1/ws",
      headers=@runtime.Headers::of([("X-Bad", "ok\r\nEvil: 1")]),
      protocols=[],
    ),
  ) catch {
    e => Err(e)
  }
  guard bad_hdr is Err(@ws.WsError::ConnectFailed(_)) else {
    fail("expected ConnectFailed on CRLF header")
  }
  let bad_proto : Result[&@ws.WsConn, @ws.WsError] = Ok(
    dialer.dial(url="ws://127.0.0.1:1/ws", headers=@runtime.Headers::new(), protocols=[
      "golem.v1\r\nX: 1",
    ]),
  ) catch {
    e => Err(e)
  }
  guard bad_proto is Err(@ws.WsError::ConnectFailed(_)) else {
    fail("expected ConnectFailed on invalid subprotocol")
  }
}
