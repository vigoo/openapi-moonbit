// Async blackbox tests for `MockTransport`.

///|
async test "mock transport records requests, returns canned JSON, and raises scripted errors" {
  let mock = @testing.MockTransport::new()
    .push_json(
      status=201,
      json=@cjson.Json::object(Map([("ok", @cjson.Json::boolean(true))])),
      headers=[("X-Req-Id", "abc")],
    )
    .push_error(@runtime.TransportError::Timeout)
  inspect(mock.remaining(), content="2")
  let req1 = @runtime.Request::new(
    http_method="POST",
    url="https://api.example.com/items",
  ).with_header("Authorization", "Bearer secret")
  let resp1 = mock.send(req1)
  inspect(resp1.status(), content="201")
  debug_inspect(resp1.headers().get("x-req-id"), content="Some(\"abc\")")
  inspect(resp1.text(), content="{\"ok\":true}")
  inspect(mock.request_count(), content="1")
  inspect(mock.remaining(), content="1")
  let err2 = Ok(
    mock.send(
      @runtime.Request::new(http_method="GET", url="https://api.example.com"),
    ),
  ) catch {
    e => Err(e)
  }
  debug_inspect(err2, content="Err(Timeout)")
  // Exhausted queue raises Protocol error
  let err3 = Ok(
    mock.send(
      @runtime.Request::new(http_method="GET", url="https://api.example.com"),
    ),
  ) catch {
    @runtime.TransportError::Protocol(msg) =>
      Err(msg.has_prefix("MockTransport"))
    _ => Err(false)
  }
  debug_inspect(err3, content="Err(true)")
}

///|
async fn[T : @runtime.Transport] call_ping(
  t : T,
) -> Int32 raise @runtime.TransportError {
  let resp = t.send(
    @runtime.Request::new(http_method="GET", url="https://example.com/ping"),
  )
  resp.status()
}

///|
async test "mock transport handler mode works polymorphically via Transport trait" {
  let mock = @testing.MockTransport::with_handler(req => {
    if req.url().has_suffix("/ping") {
      @runtime.Response::new(
        status=200,
        headers=@runtime.Headers::new(),
        body=@runtime.utf8_encode("pong"),
      )
    } else {
      raise @runtime.TransportError::InvalidUrl(req.url())
    }
  })
  inspect(call_ping(mock), content="200")
  inspect(
    mock.last_request().unwrap().url(),
    content="https://example.com/ping",
  )
}

///|
async test "MockWsDialer and MockWsConn record dials, messages, errors, and close" {
  let dialer = @testing.MockWsDialer::new()
  let conn = @testing.MockWsConn::new(incoming=[
    @ws.WsMessage::Text("welcome"),
    @ws.WsMessage::Binary(b"\x01\x02"),
  ])
  let _ = dialer
    .push_conn(conn)
    .push_error(@ws.WsError::ConnectFailed("refused"))

  let hdrs = @runtime.Headers::of([("Authorization", "Bearer tok")])
  let dyn_dialer : &@ws.WebSocketDialer = dialer as &@ws.WebSocketDialer
  let ws_conn = dyn_dialer.dial(url="wss://api.example.test/ws", headers=hdrs, protocols=[
    "golem.v1",
  ])
  hdrs.set("Authorization", "Bearer mutated")

  assert_eq(dialer.dial_count(), 1)
  assert_eq(dialer.remaining(), 1)
  let rec = dialer.last_dial().unwrap()
  assert_eq(rec.url, "wss://api.example.test/ws")
  assert_eq(rec.headers.get("Authorization"), Some("Bearer tok"))
  assert_eq(rec.protocols, ["golem.v1"])

  ws_conn.send(@ws.WsMessage::Text("hello"))
  assert_eq(ws_conn.recv(), Some(@ws.WsMessage::Text("welcome")))
  assert_eq(ws_conn.recv(), Some(@ws.WsMessage::Binary(b"\x01\x02")))
  assert_eq(ws_conn.recv(), None)
  ws_conn.close(code=1000, reason="done")
  assert_eq(conn.sent(), [@ws.WsMessage::Text("hello")])
  assert_eq(conn.close_calls(), [(1000, "done")])
  assert_eq(conn.is_closed(), true)

  let err_res = try {
    let _ = dyn_dialer.dial(
      url="wss://api.example.test/ws2",
      headers=@runtime.Headers::new(),
      protocols=[],
    )
    Ok(())
  } catch {
    @ws.WsError::ConnectFailed(msg) => Err(msg)
    _ => Err("other")
  }
  assert_eq(err_res, Err("refused"))
}
