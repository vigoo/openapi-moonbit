// Live in-process WebSocket echo test for `CoreAsyncWsDialer` (native target).

///|
async test "CoreAsyncWsDialer live echo, protocols/headers, and clean close" {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  let port = server.local_addr().port

  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((req, conn) => {
        if req.path == "/reject" {
          conn.send_response(403, "Forbidden")
          conn.end_response()
          return
        }
        let seen_auth = req.headers
          .get(@http.CaseInsensitiveString("Authorization"))
          .unwrap_or("")
        let seen_proto = req.headers
          .get(@http.CaseInsensitiveString("Sec-WebSocket-Protocol"))
          .unwrap_or("")
        let ws = @websocket.Conn::from_http_server(req, conn)
        defer ws.close()
        ws.send_text("hdr:\{seen_auth};proto:\{seen_proto}")
        try {
          for ;; {
            let msg = ws.recv()
            let data = msg.read_all()
            match msg.kind {
              @websocket.MessageKind::Text => {
                let text = @runtime.utf8_decode(data)
                if text == "bye" {
                  ws.send_close(code=@websocket.CloseCode::Normal, reason="ok")
                  break
                }
                ws.send_text("echo:" + text)
              }
              @websocket.MessageKind::Binary => ws.send_binary(data)
            }
          }
        } catch {
          _ => ()
        }
      })
    })

    let dialer = @core_async.CoreAsyncWsDialer::new()
    let conn = dialer.dial(
      url="ws://127.0.0.1:\{port}/ws",
      headers=@runtime.Headers::of([("Authorization", "Bearer wstok")]),
      protocols=["golem.v1", "golem.v2"],
    )
    assert_eq(
      conn.recv(),
      Some(@ws.WsMessage::Text("hdr:Bearer wstok;proto:golem.v1, golem.v2")),
    )
    conn.send(@ws.WsMessage::Text("hello"))
    assert_eq(conn.recv(), Some(@ws.WsMessage::Text("echo:hello")))
    conn.send(@ws.WsMessage::Binary(b"\x01\x02\x03\xFF"))
    assert_eq(conn.recv(), Some(@ws.WsMessage::Binary(b"\x01\x02\x03\xFF")))
    conn.send(@ws.WsMessage::Text("bye"))
    // Peer sent CloseCode::Normal -> recv() returns None cleanly.
    assert_eq(conn.recv(), None)
    conn.close(code=1000, reason="done")

    // Handshake rejection (403) maps to ConnectFailed.
    let rej : Result[&@ws.WsConn, @ws.WsError] = Ok(
      dialer.dial(
        url="ws://127.0.0.1:\{port}/reject",
        headers=@runtime.Headers::new(),
        protocols=[],
      ),
    ) catch {
      e => Err(e)
    }
    match rej {
      Err(@ws.WsError::ConnectFailed(msg)) if msg.contains("403") => ()
      Err(e) => fail("expected 403 ConnectFailed, got \{@debug.to_string(e)}")
      Ok(_) => fail("expected 403 ConnectFailed, got Ok")
    }

    // Invalid RFC 6455 wire close code (1006) rejected with Protocol error
    // (and underlying socket is still released via defer).
    let conn2 = dialer.dial(
      url="ws://127.0.0.1:\{port}/ws",
      headers=@runtime.Headers::new(),
      protocols=[],
    )
    let _ = conn2.recv()
    let bad_close : Result[Unit, @ws.WsError] = Ok(
      conn2.close(code=1006, reason="reserved"),
    ) catch {
      e => Err(e)
    }
    guard bad_close is Err(@ws.WsError::Protocol(_)) else {
      fail("expected Protocol error for reserved close code 1006")
    }
  })
}
