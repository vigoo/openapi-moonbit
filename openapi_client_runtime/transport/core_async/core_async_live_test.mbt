// Live in-process HTTP server tests for `CoreAsyncTransport` (native target).

///|
async test "CoreAsyncTransport live GET, POST JSON, headers, Set-Cookie, non-2xx, binary, HEAD" {
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  let port = server.local_addr().port
  let base = "http://127.0.0.1:\{port}"

  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((req, conn) => {
        match (req.meth, req.path) {
          (@http.RequestMethod::Get, "/ping") => {
            let hdrs : @http.Headers = Map([])
            hdrs[@http.CaseInsensitiveString("X-Echo-Auth")] = req.headers
              .get(@http.CaseInsensitiveString("Authorization"))
              .unwrap_or("")
            hdrs[@http.CaseInsensitiveString("X-Echo-Default")] = req.headers
              .get(@http.CaseInsensitiveString("X-Client-Default"))
              .unwrap_or("")
            hdrs[@http.CaseInsensitiveString("Content-Type")] = "application/json"
            let cookies = [
              @http.Cookie("sid", "abc123", path="/", http_only=true),
              @http.Cookie("theme", "dark", secure=true),
            ]
            conn.send_response(200, "OK", extra_headers=hdrs, cookies~)
            conn.write(b"{\"ok\":true,\"big\":18446744073709551615}")
            conn.end_response()
          }
          (@http.RequestMethod::Post, "/echo") => {
            let body = conn.read_all()
            let hdrs : @http.Headers = Map([])
            hdrs[@http.CaseInsensitiveString("X-Received-CT")] = req.headers
              .get(@http.CaseInsensitiveString("Content-Type"))
              .unwrap_or("")
            hdrs[@http.CaseInsensitiveString("X-Received-Cookie")] = req.headers
              .get(@http.CaseInsensitiveString("Cookie"))
              .unwrap_or("")
            conn.send_response(201, "Created", extra_headers=hdrs)
            conn.write(body)
            conn.end_response()
          }
          (@http.RequestMethod::Get, "/not-found") => {
            conn.send_response(404, "Not Found")
            conn.write(b"{\"error\":\"missing\"}")
            conn.end_response()
          }
          (@http.RequestMethod::Get, "/server-error") => {
            conn.send_response(500, "Internal Server Error")
            conn.write(b"boom")
            conn.end_response()
          }
          (@http.RequestMethod::Head, "/head") => {
            let hdrs : @http.Headers = Map([])
            hdrs[@http.CaseInsensitiveString("X-Head")] = "yes"
            conn.send_response(204, "No Content", extra_headers=hdrs)
            conn.end_response()
          }
          (@http.RequestMethod::Get, "/slow") => {
            @async.sleep(300)
            conn.send_response(200, "OK")
            conn.write(b"late")
            conn.end_response()
          }
          _ => {
            conn.send_response(400, "Bad Request")
            conn.end_response()
          }
        }
      })
    })

    let defaults = @runtime.Headers::of([
      ("X-Client-Default", "v1"),
      ("Authorization", "Bearer fallback"),
    ])
    let transport = @core_async.CoreAsyncTransport::new(
      default_headers=defaults,
    )
    defer transport.close()

    // 1. GET with headers + Set-Cookie + 64-bit JSON preservation.
    let get_req = @runtime.Request::new(http_method="GET", url="\{base}/ping").with_header(
      "Authorization", "Bearer tok",
    )
    let get_resp = transport.send(get_req)
    assert_eq(get_resp.status(), 200)
    assert_eq(get_resp.headers().get("x-echo-auth"), Some("Bearer tok"))
    assert_eq(get_resp.headers().get("x-echo-default"), Some("v1"))
    let set_cookies = get_resp.headers().get_all("Set-Cookie")
    assert_eq(set_cookies.length(), 2)
    assert_true(set_cookies[0].contains("sid=abc123"))
    assert_true(set_cookies[1].contains("theme=dark"))
    let json = get_resp.json()
    guard json is Object(m) &&
      m.get("big") is Some(Number(_, repr=Some("18446744073709551615"))) else {
      fail("expected preserved uint64 repr in response JSON")
    }

    // 2. POST binary + multi-value Cookie header joining.
    let payload = b"\x00\x01\x02\xFFhello"
    let post_req = @runtime.Request::new(http_method="POST", url="\{base}/echo").with_body(
      content_type="application/octet-stream",
      body=payload,
    )
    post_req.headers().append("Cookie", "a=1")
    post_req.headers().append("Cookie", "b=2")
    let post_resp = transport.send(post_req)
    assert_eq(post_resp.status(), 201)
    assert_eq(
      post_resp.headers().get("X-Received-CT"),
      Some("application/octet-stream"),
    )
    assert_eq(post_resp.headers().get("X-Received-Cookie"), Some("a=1; b=2"))
    assert_eq(post_resp.body(), payload)

    // 3. Non-2xx responses MUST be returned normally, not raised.
    let resp404 = transport.send(
      @runtime.Request::new(http_method="GET", url="\{base}/not-found"),
    )
    assert_eq(resp404.status(), 404)
    assert_eq(resp404.text(), "{\"error\":\"missing\"}")
    let resp500 = transport.send(
      @runtime.Request::new(http_method="GET", url="\{base}/server-error"),
    )
    assert_eq(resp500.status(), 500)
    assert_eq(resp500.text(), "boom")

    // 4. HEAD request returns empty body and headers.
    let head_resp = transport.send(
      @runtime.Request::new(http_method="HEAD", url="\{base}/head"),
    )
    assert_eq(head_resp.status(), 204)
    assert_eq(head_resp.headers().get("X-Head"), Some("yes"))
    assert_eq(head_resp.body(), b"")

    // 5. Timeout maps to TransportError::Timeout.
    let fast_timeout = @core_async.CoreAsyncTransport::new(timeout_ms=50)
    defer fast_timeout.close()
    let timeout_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
      fast_timeout.send(
        @runtime.Request::new(http_method="GET", url="\{base}/slow"),
      ),
    ) catch {
      e => Err(e)
    }
    assert_eq(timeout_res, Err(@runtime.TransportError::Timeout))
  })
}

///|
async test "CoreAsyncTransport connection refused maps to TransportError::Network" {
  // Bind and immediately close a local port to obtain an unused ephemeral port.
  let tmp = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  let port = tmp.local_addr().port
  tmp.close()
  let transport = @core_async.CoreAsyncTransport::new()
  defer transport.close()
  let res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(
      @runtime.Request::new(
        http_method="GET",
        url="http://127.0.0.1:\{port}/closed",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard res is Err(@runtime.TransportError::Network(_)) else {
    fail("expected Network error on closed port, got \{@debug.to_string(res)}")
  }
}
