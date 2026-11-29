// Pure all-target unit tests (native, js, wasm, wasm-gc) for `parse_wasi_p3_url`
// and `parse_wasi_p3_method`.

///|
test "parse_wasi_p3_url handles http, https, ports, IPv6, UTF-16 hosts, queries, and rejects invalid URLs" {
  assert_eq(
    @wasi_http_p3.parse_wasi_p3_url(
      "https://api.golem.cloud/v1/agents?limit=5#frag",
    ),
    (@wasi_http_p3.WasiP3Scheme::Https, "api.golem.cloud", "/v1/agents?limit=5"),
  )
  assert_eq(
    @wasi_http_p3.parse_wasi_p3_url("HTTP://127.0.0.1:9881"),
    (@wasi_http_p3.WasiP3Scheme::Http, "127.0.0.1:9881", "/"),
  )
  assert_eq(
    @wasi_http_p3.parse_wasi_p3_url("http://[::1]:8080?a=1#ignored"),
    (@wasi_http_p3.WasiP3Scheme::Http, "[::1]:8080", "/?a=1"),
  )
  assert_eq(
    @wasi_http_p3.parse_wasi_p3_url("https://xn--vg8h.example.com/v1"),
    (@wasi_http_p3.WasiP3Scheme::Https, "xn--vg8h.example.com", "/v1"),
  )
  for
    bad in [
      "", "api.golem.cloud/v1", "ftp://example.com/file", "http://", "https:///path",
      "http://:8080/x", "http://[::1/x", "http://[]:8080/x", "http://a]b/x", "http://user:pass@example.com/v1",
      "http://example.com:99999/x", "http://example.com:4294967376/x", "http://example.com/a b",
      "https://🌍.example.com/v1",
    ] {
    let res : Result[
      (@wasi_http_p3.WasiP3Scheme, String, String),
      @runtime.TransportError,
    ] = Ok(@wasi_http_p3.parse_wasi_p3_url(bad)) catch { e => Err(e) }
    guard res is Err(@runtime.TransportError::InvalidUrl(_)) else {
      fail("expected InvalidUrl for '\{bad}'")
    }
  }
}

///|
test "parse_wasi_p3_method handles standard, custom extension, and invalid methods" {
  assert_eq(
    @wasi_http_p3.parse_wasi_p3_method("get"),
    @wasi_http_p3.WasiP3Method::Get,
  )
  assert_eq(
    @wasi_http_p3.parse_wasi_p3_method("PATCH"),
    @wasi_http_p3.WasiP3Method::Patch,
  )
  assert_eq(
    @wasi_http_p3.parse_wasi_p3_method("CustomVerb"),
    @wasi_http_p3.WasiP3Method::Other("CustomVerb"),
  )
  for bad in ["", "BAD METHOD", "GET\r\n"] {
    let res : Result[@wasi_http_p3.WasiP3Method, @runtime.TransportError] = Ok(
      @wasi_http_p3.parse_wasi_p3_method(bad),
    ) catch {
      e => Err(e)
    }
    guard res is Err(@runtime.TransportError::Protocol(_)) else {
      fail("expected Protocol error for method '\{bad}'")
    }
  }
}
