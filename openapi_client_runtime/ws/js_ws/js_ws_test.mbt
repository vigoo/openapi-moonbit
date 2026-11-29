// JavaScript tests for `JsWsDialer` and `JsWsConn` using a deterministic mock
// `globalThis.WebSocket`.

///|
#external
priv type SavedWebSocket

///|
extern "js" fn install_mock_ws() -> SavedWebSocket =
  #| () => {
  #|   const prev = globalThis.WebSocket;
  #|   const recorded = [];
  #|   globalThis.__jsWsRecorded = recorded;
  #|   class MockWebSocket {
  #|     constructor(url, protocolsOrOptions) {
  #|       this.url = String(url);
  #|       this.protocolsOrOptions = protocolsOrOptions;
  #|       this.protocol = "";
  #|       this.binaryType = "blob";
  #|       this.readyState = 0; // CONNECTING
  #|       this.sent = [];
  #|       this.closedWith = null;
  #|       this._listeners = new Map();
  #|       recorded.push(this);
  #|       const u = this.url;
  #|       if (u.includes("/sync-throw")) {
  #|         throw new TypeError("mock constructor rejected arguments");
  #|       }
  #|       if (u.includes("/hang")) {
  #|         return;
  #|       }
  #|       if (u.includes("/connect-error")) {
  #|         queueMicrotask(() => {
  #|           this.readyState = 3;
  #|           this._emit("error", { message: "ECONNREFUSED" });
  #|           this._emit("close", { code: 1006, reason: "", wasClean: false });
  #|         });
  #|         return;
  #|       }
  #|       queueMicrotask(() => {
  #|         if (this.readyState !== 0) return;
  #|         if (Array.isArray(protocolsOrOptions) && protocolsOrOptions.length > 0) {
  #|           this.protocol = protocolsOrOptions[0];
  #|         } else if (protocolsOrOptions && Array.isArray(protocolsOrOptions.protocols) && protocolsOrOptions.protocols.length > 0) {
  #|           this.protocol = protocolsOrOptions.protocols[0];
  #|         }
  #|         this.readyState = 1; // OPEN
  #|         this._emit("open", {});
  #|         if (u.includes("/burst-then-close")) {
  #|           this._emit("message", { data: "first" });
  #|           const buf = new Uint8Array([1, 2, 3]).buffer;
  #|           this._emit("message", { data: buf });
  #|           this.readyState = 3;
  #|           this._emit("close", { code: 1000, reason: "done", wasClean: true });
  #|         } else if (u.includes("/blob-frame")) {
  #|           const fakeBlob = {
  #|             arrayBuffer: () => Promise.resolve(new Uint8Array([9, 8, 7]).buffer),
  #|           };
  #|           this._emit("message", { data: fakeBlob });
  #|           this._emit("message", { data: "after-blob" });
  #|           this.readyState = 3;
  #|           this._emit("close", { code: 1000, reason: "", wasClean: true });
  #|         } else if (u.includes("/abnormal-close")) {
  #|           setTimeout(() => {
  #|             if (this.readyState === 3) return;
  #|             this.readyState = 3;
  #|             this._emit("close", { code: 1006, reason: "dropped", wasClean: false });
  #|           }, 5);
  #|         } else if (u.includes("/delayed-msg")) {
  #|           setTimeout(() => {
  #|             if (this.readyState !== 1) return;
  #|             this._emit("message", { data: "later" });
  #|           }, 35);
  #|         }
  #|       });
  #|     }
  #|     addEventListener(type, fn) {
  #|       let list = this._listeners.get(type);
  #|       if (!list) {
  #|         list = [];
  #|         this._listeners.set(type, list);
  #|       }
  #|       list.push(fn);
  #|     }
  #|     removeEventListener(type, fn) {
  #|       const list = this._listeners.get(type);
  #|       if (!list) return;
  #|       const idx = list.indexOf(fn);
  #|       if (idx >= 0) list.splice(idx, 1);
  #|     }
  #|     _emit(type, ev) {
  #|       const list = this._listeners.get(type);
  #|       if (!list) return;
  #|       for (const fn of list.slice()) {
  #|         fn(ev);
  #|       }
  #|     }
  #|     send(data) {
  #|       if (this.readyState !== 1) {
  #|         throw new Error("socket not open");
  #|       }
  #|       this.sent.push(data);
  #|       if (this.url.includes("/echo")) {
  #|         if (typeof data === "string") {
  #|           queueMicrotask(() => this._emit("message", { data: "echo:" + data }));
  #|         } else if (data instanceof Uint8Array) {
  #|           const copy = new Uint8Array(data);
  #|           queueMicrotask(() => this._emit("message", { data: copy.buffer }));
  #|         }
  #|       }
  #|     }
  #|     close(code, reason) {
  #|       this.closedWith = { code: code === undefined ? 1000 : code, reason: reason || "" };
  #|       this.readyState = 3;
  #|       queueMicrotask(() => {
  #|         this._emit("close", {
  #|           code: this.closedWith.code,
  #|           reason: this.closedWith.reason,
  #|           wasClean: true,
  #|         });
  #|       });
  #|     }
  #|   }
  #|   globalThis.WebSocket = MockWebSocket;
  #|   return prev;
  #| }

///|
extern "js" fn restore_ws(prev : SavedWebSocket) -> Unit =
  #| (prev) => {
  #|   globalThis.WebSocket = prev;
  #|   delete globalThis.__jsWsRecorded;
  #| }

///|
extern "js" fn last_mock_ws_summary() -> String =
  #| () => {
  #|   const list = globalThis.__jsWsRecorded || [];
  #|   if (list.length === 0) return "";
  #|   const last = list[list.length - 1];
  #|   return JSON.stringify({
  #|     url: last.url,
  #|     arg: last.protocolsOrOptions === undefined ? null : last.protocolsOrOptions,
  #|     protocol: last.protocol,
  #|     binaryType: last.binaryType,
  #|     closedWith: last.closedWith,
  #|   });
  #| }

///|
async test "JsWsDialer validates URLs, subprotocols, headers, and timeout<=0" {
  let dialer = @js_ws.JsWsDialer::new()
  for
    bad_url in [
      "", "http://example.com/ws", "https://example.com/ws", "ws://example.com/ws#frag",
      "ws://", "ws://a]b/ws", "ws://example.com/a b",
    ] {
    let res : Result[&@ws.WsConn, @ws.WsError] = Ok(
      dialer.dial(url=bad_url, headers=@runtime.Headers::new(), protocols=[]),
    ) catch {
      e => Err(e)
    }
    guard res is Err(@ws.WsError::ConnectFailed(_)) else {
      fail("expected ConnectFailed for '\{bad_url}'")
    }
  }
  let bad_proto : Result[&@ws.WsConn, @ws.WsError] = Ok(
    dialer.dial(url="wss://example.com/ws", headers=@runtime.Headers::new(), protocols=[
      "bad proto",
    ]),
  ) catch {
    e => Err(e)
  }
  guard bad_proto is Err(@ws.WsError::ConnectFailed(_)) else {
    fail("expected ConnectFailed for invalid subprotocol")
  }
  let dup_proto : Result[&@ws.WsConn, @ws.WsError] = Ok(
    dialer.dial(url="wss://example.com/ws", headers=@runtime.Headers::new(), protocols=[
      "golem.v1", "golem.v1",
    ]),
  ) catch {
    e => Err(e)
  }
  guard dup_proto is Err(@ws.WsError::ConnectFailed(_)) else {
    fail("expected ConnectFailed for duplicate subprotocol")
  }
  let bad_hdr : Result[&@ws.WsConn, @ws.WsError] = Ok(
    dialer.dial(
      url="wss://example.com/ws",
      headers=@runtime.Headers::of([("Bad Header", "x")]),
      protocols=[],
    ),
  ) catch {
    e => Err(e)
  }
  guard bad_hdr is Err(@ws.WsError::ConnectFailed(_)) else {
    fail("expected ConnectFailed for invalid header name")
  }
  let bad_timeout = @js_ws.JsWsDialer::new(connect_timeout_ms=0)
  let t_res : Result[&@ws.WsConn, @ws.WsError] = Ok(
    bad_timeout.dial(
      url="wss://example.com/ws",
      headers=@runtime.Headers::new(),
      protocols=[],
    ),
  ) catch {
    e => Err(e)
  }
  guard t_res is Err(@ws.WsError::ConnectFailed(_)) else {
    fail("expected ConnectFailed for connect_timeout_ms=0")
  }
}

///|
async test "JsWsDialer and JsWsConn end-to-end against mocked WebSocket" {
  let saved = install_mock_ws()
  defer restore_ws(saved)

  // 1. Header modes: Ignore, default Reject, and NodeOptions + dial_js protocol()/url()
  let ignore_dialer = @js_ws.JsWsDialer::new(
    default_headers=@runtime.Headers::of([("Authorization", "Bearer tok")]),
    header_mode=@js_ws.JsWsHeaderMode::Ignore,
  )
  let c1 = ignore_dialer.dial_js(
    url="wss://api.example.test/echo",
    headers=@runtime.Headers::of([("X-Custom", "1")]),
    protocols=["v1", "v2"],
  )
  assert_eq(c1.protocol(), "v1")
  assert_eq(c1.url(), "wss://api.example.test/echo")
  let s1 = last_mock_ws_summary()
  if !s1.contains("\"arg\":[\"v1\",\"v2\"]") {
    fail("unexpected s1: \{s1}")
  }
  assert_true(s1.contains("\"binaryType\":\"arraybuffer\""))
  assert_true(!s1.contains("Authorization"))
  c1.close(code=1000, reason="done")

  // Default header_mode is Reject so auth/custom headers are never silently dropped
  let reject_dialer = @js_ws.JsWsDialer::new()
  let rej_res : Result[&@ws.WsConn, @ws.WsError] = Ok(
    reject_dialer.dial(
      url="wss://api.example.test/echo",
      headers=@runtime.Headers::of([("Authorization", "Bearer tok")]),
      protocols=[],
    ),
  ) catch {
    e => Err(e)
  }
  guard rej_res is Err(@ws.WsError::ConnectFailed(_)) else {
    fail("expected ConnectFailed in Reject mode")
  }
  let c2 = reject_dialer.dial(
    url="wss://api.example.test/echo",
    headers=@runtime.Headers::of([("Upgrade", "websocket")]),
    protocols=[],
  )
  c2.close(code=1000, reason="")

  let node_dialer = @js_ws.JsWsDialer::new(
    default_headers=@runtime.Headers::of([
      ("X-Default", "from-default"),
      ("Authorization", "Bearer old"),
    ]),
    header_mode=@js_ws.JsWsHeaderMode::NodeOptions,
  )
  let req_hdrs = @runtime.Headers::new()
  req_hdrs.append("Authorization", "Bearer new")
  req_hdrs.append("Cookie", "a=1")
  req_hdrs.append("Cookie", "b=2")
  req_hdrs.append("Host", "spoofed.example")
  let c3 = node_dialer.dial(
    url="wss://api.example.test/echo",
    headers=req_hdrs,
    protocols=["golem.v1"],
  )
  let s3 = last_mock_ws_summary()
  assert_true(s3.contains("\"Authorization\":\"Bearer new\""))
  assert_true(s3.contains("\"X-Default\":\"from-default\""))
  assert_true(s3.contains("\"Cookie\":\"a=1; b=2\""))
  assert_true(!s3.contains("spoofed.example"))
  assert_true(s3.contains("\"protocols\":[\"golem.v1\"]"))
  c3.close(code=1000, reason="")

  // 2. Echo send/recv, WHATWG close validation, burst before close, and Blob ordering
  let dialer = @js_ws.JsWsDialer::new()
  let echo = dialer.dial(
    url="wss://api.example.test/echo",
    headers=@runtime.Headers::new(),
    protocols=[],
  )
  echo.send(@ws.WsMessage::Text("hello"))
  debug_inspect(echo.recv(), content="Some(Text(\"echo:hello\"))")
  echo.send(@ws.WsMessage::Binary(b"\xde\xad\xbe\xef"))
  debug_inspect(
    echo.recv(),
    content="Some(Binary(<Bytes: [0xde, 0xad, 0xbe, 0xef]>))",
  )

  let bad_close : Result[Unit, @ws.WsError] = Ok(
    echo.close(code=1001, reason="away"),
  ) catch {
    e => Err(e)
  }
  guard bad_close is Err(@ws.WsError::Protocol(_)) else {
    fail("expected Protocol error for close code 1001")
  }
  let long_reason = String::make(124, 'x')
  let bad_reason : Result[Unit, @ws.WsError] = Ok(
    echo.close(code=1000, reason=long_reason),
  ) catch {
    e => Err(e)
  }
  guard bad_reason is Err(@ws.WsError::Protocol(_)) else {
    fail("expected Protocol error for 124-byte close reason")
  }

  echo.close(code=1000, reason="bye")
  echo.close(code=1000, reason="bye")
  debug_inspect(echo.recv(), content="None")
  let send_after : Result[Unit, @ws.WsError] = Ok(
    echo.send(@ws.WsMessage::Text("nope")),
  ) catch {
    e => Err(e)
  }
  guard send_after is Err(@ws.WsError::Io(_)) else {
    fail("expected Io error when sending after local close")
  }

  let burst = dialer.dial(
    url="wss://api.example.test/burst-then-close",
    headers=@runtime.Headers::new(),
    protocols=[],
  )
  debug_inspect(burst.recv(), content="Some(Text(\"first\"))")
  debug_inspect(
    burst.recv(),
    content="Some(Binary(<Bytes: [0x01, 0x02, 0x03]>))",
  )
  debug_inspect(burst.recv(), content="None")

  let blob_conn = dialer.dial(
    url="wss://api.example.test/blob-frame",
    headers=@runtime.Headers::new(),
    protocols=[],
  )
  debug_inspect(
    blob_conn.recv(),
    content="Some(Binary(<Bytes: [0x09, 0x08, 0x07]>))",
  )
  debug_inspect(blob_conn.recv(), content="Some(Text(\"after-blob\"))")
  debug_inspect(blob_conn.recv(), content="None")

  // 3. Connect errors, timeouts, abnormal close, and recv cancellation
  let sync_err : Result[&@ws.WsConn, @ws.WsError] = Ok(
    dialer.dial(
      url="wss://api.example.test/sync-throw",
      headers=@runtime.Headers::new(),
      protocols=[],
    ),
  ) catch {
    e => Err(e)
  }
  guard sync_err is Err(@ws.WsError::ConnectFailed(msg)) &&
    msg.contains("rejected") else {
    fail("expected ConnectFailed on sync throw")
  }

  let async_err : Result[&@ws.WsConn, @ws.WsError] = Ok(
    dialer.dial(
      url="wss://api.example.test/connect-error",
      headers=@runtime.Headers::new(),
      protocols=[],
    ),
  ) catch {
    e => Err(e)
  }
  guard async_err is Err(@ws.WsError::ConnectFailed(msg)) &&
    msg.contains("ECONNREFUSED") else {
    fail("expected ConnectFailed on async error")
  }

  let timeout_dialer = @js_ws.JsWsDialer::new(connect_timeout_ms=20)
  let to_err : Result[&@ws.WsConn, @ws.WsError] = Ok(
    timeout_dialer.dial(
      url="wss://api.example.test/hang",
      headers=@runtime.Headers::new(),
      protocols=[],
    ),
  ) catch {
    e => Err(e)
  }
  match to_err {
    Err(@ws.WsError::ConnectFailed(msg)) if msg.contains("timed out") => ()
    Err(e) =>
      fail("expected ConnectFailed(timed out), got \{@debug.to_string(e)}")
    Ok(_) => fail("expected ConnectFailed(timed out), got Ok")
  }

  let abnormal = dialer.dial(
    url="wss://api.example.test/abnormal-close",
    headers=@runtime.Headers::new(),
    protocols=[],
  )
  let ab_res : Result[@ws.WsMessage?, @ws.WsError] = Ok(abnormal.recv()) catch {
    e => Err(e)
  }
  guard ab_res is Err(@ws.WsError::Closed(code=1006, reason="dropped")) else {
    fail("expected Closed(1006, dropped), got \{@debug.to_string(ab_res)}")
  }
  debug_inspect(abnormal.recv(), content="None")

  let delayed = dialer.dial(
    url="wss://api.example.test/delayed-msg",
    headers=@runtime.Headers::new(),
    protocols=[],
  )
  let timed_out = @async.with_timeout_opt(10, () => delayed.recv())
  assert_true(timed_out is None)
  debug_inspect(delayed.recv(), content="Some(Text(\"later\"))")
  delayed.close(code=1000, reason="")
}
