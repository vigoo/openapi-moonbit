// Pure cross-target unit tests (all 4 targets including wasm-gc) for
// `WasiHttpTransport`, `parse_wasi_url`, and `parse_wasi_method`.

///|
priv struct FakeWasiHandler {
  mut last_req : @wasi_http.WasiRequest?
  next_response : @wasi_http.WasiResponse?
  next_error : @wasi_http.WasiHttpError?
}

///|
impl @wasi_http.WasiOutgoingHandler for FakeWasiHandler with fn handle(
  self,
  req,
) {
  self.last_req = Some(req)
  match self.next_error {
    Some(e) => raise e
    None =>
      match self.next_response {
        Some(r) => r
        None => { status: 200, headers: [], body: b"", }
      }
  }
}

///|
test "parse_wasi_url handles http, https, ports, IPv6, queries, and strips fragments" {
  assert_eq(
    @wasi_http.parse_wasi_url(
      "https://api.golem.cloud/v1/components?limit=10#frag",
    ),
    (@wasi_http.WasiScheme::Https, "api.golem.cloud", "/v1/components?limit=10"),
  )
  assert_eq(
    @wasi_http.parse_wasi_url("HTTP://127.0.0.1:9881"),
    (@wasi_http.WasiScheme::Http, "127.0.0.1:9881", "/"),
  )
  assert_eq(
    @wasi_http.parse_wasi_url("http://[::1]:8080?a=1#ignored"),
    (@wasi_http.WasiScheme::Http, "[::1]:8080", "/?a=1"),
  )
  // Punycode IDN host passes; raw non-ASCII emoji host is rejected
  assert_eq(
    @wasi_http.parse_wasi_url("https://xn--vg8h.example.com/v1"),
    (@wasi_http.WasiScheme::Https, "xn--vg8h.example.com", "/v1"),
  )
  for
    bad in [
      "", "api.golem.cloud/v1", "ftp://example.com/file", "http://", "https:///path",
      "http://:8080/x", "http://[::1/x", "http://[]:8080/x", "http://a]b/x", "http://user:pass@example.com/v1",
      "http://example.com:99999/x", "http://example.com:4294967376/x", "http://example.com/a b",
      "https://🌍.example.com/v1",
    ] {
    let res : Result[
      (@wasi_http.WasiScheme, String, String),
      @runtime.TransportError,
    ] = Ok(@wasi_http.parse_wasi_url(bad)) catch { e => Err(e) }
    guard res is Err(@runtime.TransportError::InvalidUrl(_)) else {
      fail("expected InvalidUrl for '\{bad}'")
    }
  }
}

///|
test "WasiHttpTransport send_sync marshals request, headers, timeouts, and responses" {
  let handler : FakeWasiHandler = {
    last_req: None,
    next_response: Some({
      status: 201,
      headers: [
        ("Content-Type", b"application/json"),
        ("Set-Cookie", b"s=1; Path=/"),
        ("Set-Cookie", b"s=2; Secure"),
      ],
      body: b"{\"id\":42}",
    }),
    next_error: None,
  }
  let transport = @wasi_http.WasiHttpTransport::new(
    handler,
    default_headers=@runtime.Headers::of([
      ("User-Agent", "golem-wasi/0.1"),
      ("Authorization", "Bearer default"),
    ]),
    connect_timeout_ms=5000UL,
    first_byte_timeout_ms=10000UL,
    between_bytes_timeout_ms=2000UL,
  )
  let req = @runtime.Request::new(
      http_method="POST",
      url="https://cloud.golem.cloud/v1/workers?env=prod#frag",
    )
    .with_header("Authorization", "Bearer override")
    .with_body(content_type="application/json", body=b"{}")
  let resp = transport.send_sync(req)
  assert_eq(resp.status(), 201)
  assert_eq(resp.text(), "{\"id\":42}")
  assert_eq(resp.headers().get_all("set-cookie"), ["s=1; Path=/", "s=2; Secure"])

  let captured = handler.last_req.unwrap()
  assert_eq(captured.http_method, @wasi_http.WasiMethod::Post)
  assert_eq(captured.scheme, @wasi_http.WasiScheme::Https)
  assert_eq(captured.authority, "cloud.golem.cloud")
  assert_eq(captured.path_with_query, "/v1/workers?env=prod")
  assert_eq(captured.connect_timeout_ns, Some(5_000_000_000UL))
  assert_eq(captured.first_byte_timeout_ns, Some(10_000_000_000UL))
  assert_eq(captured.between_bytes_timeout_ns, Some(2_000_000_000UL))
  assert_eq(captured.body, Some(b"{}"))
  // Default Authorization overridden; User-Agent preserved.
  assert_eq(captured.headers, [
    ("User-Agent", b"golem-wasi/0.1"),
    ("Authorization", b"Bearer override"),
    ("Content-Type", b"application/json"),
  ])
}

///|
test "WasiHttpTransport maps WasiHttpError variants to TransportError" {
  let cases : Array[(@wasi_http.WasiHttpError, @runtime.TransportError)] = [
    (@wasi_http.WasiHttpError::Timeout, @runtime.TransportError::Timeout),
    (@wasi_http.WasiHttpError::Cancelled, @runtime.TransportError::Cancelled),
    (
      @wasi_http.WasiHttpError::Network("dns failed"),
      @runtime.TransportError::Network("dns failed"),
    ),
    (
      @wasi_http.WasiHttpError::Protocol("bad status"),
      @runtime.TransportError::Protocol("bad status"),
    ),
    (
      @wasi_http.WasiHttpError::InvalidUrl("bad"),
      @runtime.TransportError::InvalidUrl("bad"),
    ),
  ]
  for pair in cases {
    let handler : FakeWasiHandler = {
      last_req: None,
      next_response: None,
      next_error: Some(pair.0),
    }
    let transport = @wasi_http.WasiHttpTransport::new(handler)
    let res : Result[@runtime.Response, @runtime.TransportError] = Ok(
      transport.send_sync(
        @runtime.Request::new(http_method="GET", url="https://example.com/"),
      ),
    ) catch {
      e => Err(e)
    }
    assert_eq(res, Err(pair.1))
  }
}

///|
test "WasiHttpTransport saturates timeout overflow and rejects CRLF headers and GET body" {
  let handler : FakeWasiHandler = {
    last_req: None,
    next_response: None,
    next_error: None,
  }
  let transport = @wasi_http.WasiHttpTransport::new(
    handler,
    connect_timeout_ms=18_446_744_073_710UL,
  )
  let _ = transport.send_sync(
    @runtime.Request::new(http_method="GET", url="https://example.com/ok"),
  )
  assert_eq(
    handler.last_req.unwrap().connect_timeout_ns,
    Some(18_446_744_073_709_551_615UL),
  )
  let crlf_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send_sync(
      @runtime.Request::new(http_method="GET", url="https://example.com/ok").with_header(
        "X-Bad", "v\r\nEvil: 1",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard crlf_res is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on CRLF header")
  }
  let gb_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send_sync(
      @runtime.Request::new(http_method="GET", url="https://example.com/ok").with_body(
        content_type="text/plain",
        body=b"nope",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard gb_res is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on GET body")
  }
}
