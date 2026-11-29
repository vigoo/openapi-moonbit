// Cross-target unit tests for `CoreAsyncTransport` validation and error mapping
// (runs on native, js, and wasm).

///|
async test "CoreAsyncTransport rejects empty and malformed URLs" {
  let transport = @core_async.CoreAsyncTransport::new()
  defer transport.close()
  let bad_urls = [
    "", "example.com/no-scheme", "ftp://example.com/file", "http://", "https:///only-path",
    "http://:8080/no-host", "http://[]:8080/empty-ipv6", "http://[::1/unclosed",
    "http://example.com:99999/bad-port", "http://user:pass@example.com/userinfo",
    "http://example.com/has space", "http://example.com/has\r\ncrlf",
  ]
  for url in bad_urls {
    let req = @runtime.Request::new(http_method="GET", url~)
    let res : Result[@runtime.Response, @runtime.TransportError] = Ok(
      transport.send(req),
    ) catch {
      e => Err(e)
    }
    guard res is Err(@runtime.TransportError::InvalidUrl(_)) else {
      fail("expected InvalidUrl for '\{url}', got \{@debug.to_string(res)}")
    }
  }
}

///|
async test "CoreAsyncTransport rejects empty or illegal HTTP methods" {
  let transport = @core_async.CoreAsyncTransport::new()
  defer transport.close()
  for bad_method in ["", "GET POST", "BAD\r\nMETHOD"] {
    let req = @runtime.Request::new(
      http_method=bad_method,
      url="http://127.0.0.1:1/test",
    )
    let res : Result[@runtime.Response, @runtime.TransportError] = Ok(
      transport.send(req),
    ) catch {
      e => Err(e)
    }
    guard res is Err(@runtime.TransportError::Protocol(_)) else {
      fail(
        "expected Protocol error for method '\{bad_method}', got \{@debug.to_string(res)}",
      )
    }
  }
}

///|
async test "CoreAsyncTransport rejects CRLF headers, GET body, and non-positive timeout" {
  let transport = @core_async.CoreAsyncTransport::new()
  defer transport.close()
  let crlf_req = @runtime.Request::new(
    http_method="GET",
    url="http://127.0.0.1:1/x",
  ).with_header("X-Test", "ok\r\nX-Injected: evil")
  let crlf_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(crlf_req),
  ) catch {
    e => Err(e)
  }
  guard crlf_res is Err(@runtime.TransportError::Protocol(_)) else {
    fail(
      "expected Protocol error on CRLF header, got \{@debug.to_string(crlf_res)}",
    )
  }
  let get_body_req = @runtime.Request::new(
    http_method="GET",
    url="http://127.0.0.1:1/x",
  ).with_body(content_type="text/plain", body=b"nope")
  let gb_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(get_body_req),
  ) catch {
    e => Err(e)
  }
  guard gb_res is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on GET body, got \{@debug.to_string(gb_res)}")
  }
  let zero_timeout = @core_async.CoreAsyncTransport::new(timeout_ms=0)
  defer zero_timeout.close()
  let to_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    zero_timeout.send(
      @runtime.Request::new(http_method="GET", url="http://127.0.0.1:1/x"),
    ),
  ) catch {
    e => Err(e)
  }
  assert_eq(to_res, Err(@runtime.TransportError::Timeout))
}
