// Async tests for `WasiHttpP3Transport` (native, js, wasm).

///|
priv struct FakeP3Client {
  mut last_req : @wasi_http_p3.WasiP3Request?
  next_response : @wasi_http_p3.WasiP3Response?
  next_error : @wasi_http_p3.WasiP3Error?
}

///|
#warnings("-unused_async")
impl @wasi_http_p3.WasiP3Client for FakeP3Client with fn send(self, req) {
  self.last_req = Some(req)
  match self.next_error {
    Some(e) => raise e
    None =>
      match self.next_response {
        Some(r) => r
        None => { status: 200, headers: [], trailers: [], body: b"", }
      }
  }
}

///|
async fn[T : @runtime.Transport] dispatch_transport(
  t : T,
  req : @runtime.Request,
) -> @runtime.Response raise @runtime.TransportError {
  t.send(req)
}

///|
async test "WasiHttpP3Transport marshals async requests, headers, trailers, timeouts, and responses" {
  let client : FakeP3Client = {
    last_req: None,
    next_response: Some({
      status: 201,
      headers: [
        ("Content-Type", b"application/json"),
        ("Set-Cookie", b"s=1; Path=/"),
        ("Set-Cookie", b"s=2; Secure"),
      ],
      trailers: [("X-Trailer-Digest", b"sha256=abc")],
      body: b"{\"p3\":true}",
    }),
    next_error: None,
  }
  let transport = @wasi_http_p3.WasiHttpP3Transport::new(
    client,
    default_headers=@runtime.Headers::of([
      ("User-Agent", "golem-wasi-p3/0.1"),
      ("Authorization", "Bearer fallback"),
    ]),
    connect_timeout_ms=5000UL,
    first_byte_timeout_ms=10000UL,
    between_bytes_timeout_ms=18_446_744_073_710UL,
  )
  let req = @runtime.Request::new(
      http_method="POST",
      url="https://cloud.golem.cloud/v1/agents?env=prod#frag",
    )
    .with_header("Authorization", "Bearer real")
    .with_body(content_type="application/json", body=b"{\"x\":1}")
  let resp = dispatch_transport(transport, req)
  assert_eq(resp.status(), 201)
  assert_eq(resp.text(), "{\"p3\":true}")
  assert_eq(resp.headers().get_all("set-cookie"), ["s=1; Path=/", "s=2; Secure"])
  assert_eq(resp.headers().get("x-trailer-digest"), Some("sha256=abc"))

  let captured = client.last_req.unwrap()
  assert_eq(captured.http_method, @wasi_http_p3.WasiP3Method::Post)
  assert_eq(captured.scheme, @wasi_http_p3.WasiP3Scheme::Https)
  assert_eq(captured.authority, "cloud.golem.cloud")
  assert_eq(captured.path_with_query, "/v1/agents?env=prod")
  assert_eq(captured.connect_timeout_ns, Some(5_000_000_000UL))
  assert_eq(captured.first_byte_timeout_ns, Some(10_000_000_000UL))
  // Overflow saturates to UInt64::MAX
  assert_eq(
    captured.between_bytes_timeout_ns,
    Some(18_446_744_073_709_551_615UL),
  )
  assert_eq(captured.body, Some(b"{\"x\":1}"))
  assert_eq(captured.headers, [
    ("User-Agent", b"golem-wasi-p3/0.1"),
    ("Authorization", b"Bearer real"),
    ("Content-Type", b"application/json"),
  ])
}

///|
async test "WasiHttpP3Transport::from_fn, validation, and error mapping" {
  let transport = @wasi_http_p3.WasiHttpP3Transport::from_fn(req => {
    @async.pause()
    match req.path_with_query {
      "/timeout" => raise @wasi_http_p3.WasiP3Error::Timeout("connect")
      "/cancel" => raise @wasi_http_p3.WasiP3Error::Cancelled
      "/net" => raise @wasi_http_p3.WasiP3Error::Network("refused")
      "/proto" => raise @wasi_http_p3.WasiP3Error::Protocol("bad frame")
      "/hdr" => raise @wasi_http_p3.WasiP3Error::Header("forbidden")
      "/url" => raise @wasi_http_p3.WasiP3Error::InvalidUrl("bad")
      _ => { status: 404, headers: [], trailers: [], body: b"missing", }
    }
  })

  // Non-2xx returns normally
  let r404 = dispatch_transport(
    transport,
    @runtime.Request::new(http_method="GET", url="https://example.com/nope"),
  )
  assert_eq(r404.status(), 404)
  assert_eq(r404.text(), "missing")

  let cases : Array[(String, @runtime.TransportError)] = [
    ("/timeout", @runtime.TransportError::Timeout),
    ("/cancel", @runtime.TransportError::Cancelled),
    ("/net", @runtime.TransportError::Network("refused")),
    ("/proto", @runtime.TransportError::Protocol("bad frame")),
    ("/hdr", @runtime.TransportError::Protocol("HTTP header error: forbidden")),
    ("/url", @runtime.TransportError::InvalidUrl("bad")),
  ]
  for pair in cases {
    let res : Result[@runtime.Response, @runtime.TransportError] = Ok(
      transport.send(
        @runtime.Request::new(
          http_method="GET",
          url="https://example.com" + pair.0,
        ),
      ),
    ) catch {
      e => Err(e)
    }
    assert_eq(res, Err(pair.1))
  }

  // CRLF header injection and GET body rejected before calling client
  let crlf : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(
      @runtime.Request::new(http_method="GET", url="https://example.com/ok").with_header(
        "X-Bad", "v\r\nEvil: 1",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard crlf is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on CRLF header")
  }
  let get_body : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(
      @runtime.Request::new(http_method="GET", url="https://example.com/ok").with_body(
        content_type="text/plain",
        body=b"nope",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard get_body is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on GET body")
  }
}
