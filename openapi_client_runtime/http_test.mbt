// Blackbox tests for the root sans-IO runtime package.

///|
test "headers are case-insensitive, multi-value, and preserve insertion order" {
  let h = @openapi_client_runtime.Headers::new()
  inspect(h.is_empty(), content="true")
  h.append("Set-Cookie", "a=1")
  h.append("set-cookie", "b=2")
  h.append("Content-Type", "application/json")
  inspect(h.length(), content="3")
  inspect(h.contains("SET-COOKIE"), content="true")
  debug_inspect(h.get("SET-COOKIE"), content="Some(\"a=1\")")
  debug_inspect(h.get_all("set-cookie"), content="[\"a=1\", \"b=2\"]")
  // set replaces all case-insensitive occurrences
  h.set("set-cookie", "c=3")
  debug_inspect(h.get_all("Set-Cookie"), content="[\"c=3\"]")
  inspect(h.length(), content="2")
  h.remove("CONTENT-TYPE")
  inspect(h.contains("content-type"), content="false")
  inspect(h.length(), content="1")
}

///|
test "request builders and response json preserve 64-bit integer reprs" {
  let req = @openapi_client_runtime.Request::new(
      http_method="POST",
      url="https://api.golem.cloud/v1/items",
    )
    .with_header("Authorization", "Bearer tok")
    .with_json_body(
      @json.Json::object(
        Map([
          (
            "id",
            @json.Json::number(
              18446744073709551615.0,
              repr="18446744073709551615",
            ),
          ),
        ]),
      ),
    )
  inspect(req.http_method(), content="POST")
  inspect(req.url(), content="https://api.golem.cloud/v1/items")
  debug_inspect(
    req.headers().get("authorization"),
    content="Some(\"Bearer tok\")",
  )
  debug_inspect(
    req.headers().get("content-type"),
    content="Some(\"application/json\")",
  )
  let body = req.body().unwrap()
  let resp = @openapi_client_runtime.Response::new(
    status=200,
    headers=@openapi_client_runtime.Headers::of([
      ("Content-Type", "application/json"),
    ]),
    body~,
  )
  inspect(resp.status(), content="200")
  match resp.json() {
    @json.Object(map) =>
      match map.get("id") {
        Some(@json.Number(_, repr=Some(text))) =>
          inspect(text, content="18446744073709551615")
        _ => fail("expected preserved uint64 number repr")
      }
    _ => fail("expected JSON object")
  }
}

///|
test "utf8 encode/decode round-trips unicode and rejects invalid bytes in strict mode" {
  let text = "héllo 🌍 Golem"
  let bytes = @openapi_client_runtime.utf8_encode(text)
  inspect(@openapi_client_runtime.utf8_decode(bytes), content=text)
  inspect(@openapi_client_runtime.utf8_decode_strict(bytes), content=text)
  let invalid = Bytes::from_array([b'\xFF', b'\xFE'])
  let strict_res = Ok(@openapi_client_runtime.utf8_decode_strict(invalid)) catch {
    _ => Err("bad")
  }
  inspect(strict_res is Err(_), content="true")
}

///|
test "headers equality is ASCII case-insensitive and response headers are isolated" {
  let h1 = @openapi_client_runtime.Headers::of([
    ("Content-Type", "application/json"),
    ("X-Trace-Id", "abc"),
  ])
  let h2 = @openapi_client_runtime.Headers::of([
    ("content-type", "application/json"),
    ("x-trace-id", "abc"),
  ])
  assert_eq(h1, h2)
  let resp = @openapi_client_runtime.Response::new(
    status=200,
    headers=h1,
    body=b"{\"a\":\"\xFF\"}",
  )
  // Mutating original headers or returned copy does not mutate Response.
  h1.set("X-Trace-Id", "mutated")
  let got = resp.headers()
  got.set("X-Trace-Id", "mutated2")
  assert_eq(resp.headers().get("x-trace-id"), Some("abc"))
  // Response::json rejects invalid UTF-8 instead of silently emitting U+FFFD.
  let bad_json = Ok(resp.json()) catch { _ => Err("invalid") }
  assert_eq(bad_json is Err(_), true)
}

///|
test "split_absolute_url validates Punycode/IPv6 hosts and rejects malformed/overflowing authorities" {
  assert_eq(
    @openapi_client_runtime.split_absolute_url(
      "https://xn--vg8h.example.com/v1?x=1#f",
    ),
    Some(("https", "xn--vg8h.example.com", "/v1?x=1", true)),
  )
  assert_eq(
    @openapi_client_runtime.split_absolute_url("http://[::1]:8080?q=1"),
    Some(("http", "[::1]:8080", "/?q=1", false)),
  )
  for
    bad in [
      "https://🌍.example.com/v1", "https://user:pass@example.com/v1", "http://[]:8080/x",
      "http://[::1/x", "http://a]b/x", "http://[[::1]]/x", "http://[not-an-ipv6]/x",
      "http://example.com:99999/x", "http://example.com:4294967376/v1", "http://example.com:0/x",
      "http://example.com:abc/x", "http://:8080/x", "http://evil.com\\good.com/x",
    ] {
    assert_eq(@openapi_client_runtime.split_absolute_url(bad), None)
  }
}

///|
test "Headers Debug redacts sensitive headers and is_valid_header_value rejects non-ASCII" {
  let h = @openapi_client_runtime.Headers::of([
    ("Authorization", "Bearer super-secret-token"),
    ("X-Api-Key", "key-123"),
    ("Cookie", "sid=abc"),
    ("X-Trace-Id", "trace-42"),
  ])
  let dbg = @debug.to_string(h)
  assert_eq(dbg.contains("super-secret-token"), false)
  assert_eq(dbg.contains("key-123"), false)
  assert_eq(dbg.contains("sid=abc"), false)
  assert_eq(dbg.contains("<redacted>"), true)
  assert_eq(dbg.contains("trace-42"), true)
  assert_eq(@openapi_client_runtime.is_valid_header_value("ascii-ok\t1"), true)
  assert_eq(
    @openapi_client_runtime.is_valid_header_value("bad\u{2014}dash"),
    false,
  )
  assert_eq(
    @openapi_client_runtime.is_valid_header_value("bad\r\ninject"),
    false,
  )
}

///|
test "parse_retry_after_ms parses valid seconds and rejects non-numeric" {
  assert_eq(@openapi_client_runtime.parse_retry_after_ms("0"), Some(0))
  assert_eq(@openapi_client_runtime.parse_retry_after_ms("12"), Some(12000))
  assert_eq(@openapi_client_runtime.parse_retry_after_ms("  3  "), Some(3000))
  assert_eq(@openapi_client_runtime.parse_retry_after_ms("-5"), None)
  assert_eq(@openapi_client_runtime.parse_retry_after_ms("abc"), None)
  assert_eq(@openapi_client_runtime.parse_retry_after_ms(""), None)
}

///|
test "TransportError implements Show and to_string with human-readable messages" {
  let net = @openapi_client_runtime.TransportError::Network(
    "connection refused",
  )
  let net_empty = @openapi_client_runtime.TransportError::Network("")
  let inv = @openapi_client_runtime.TransportError::InvalidUrl("bad scheme")
  let inv_empty = @openapi_client_runtime.TransportError::InvalidUrl("")
  let proto = @openapi_client_runtime.TransportError::Protocol("unexpected EOF")
  let proto_empty = @openapi_client_runtime.TransportError::Protocol("")
  let timeout = @openapi_client_runtime.TransportError::Timeout
  let cancelled = @openapi_client_runtime.TransportError::Cancelled

  assert_eq(net.to_string(), "Network error: connection refused")
  assert_eq(
    "Request failed: \{net}",
    "Request failed: Network error: connection refused",
  )
  assert_eq(net_empty.to_string(), "Network error")

  assert_eq(inv.to_string(), "Invalid URL: bad scheme")
  assert_eq("Request failed: \{inv}", "Request failed: Invalid URL: bad scheme")
  assert_eq(inv_empty.to_string(), "Invalid URL")

  assert_eq(proto.to_string(), "Protocol error: unexpected EOF")
  assert_eq(
    "Request failed: \{proto}",
    "Request failed: Protocol error: unexpected EOF",
  )
  assert_eq(proto_empty.to_string(), "Protocol error")

  assert_eq(timeout.to_string(), "Request timed out")
  assert_eq("Request failed: \{timeout}", "Request failed: Request timed out")

  assert_eq(cancelled.to_string(), "Request cancelled")
  assert_eq("Request failed: \{cancelled}", "Request failed: Request cancelled")

  // Erased `Error` value also dispatches to `TransportError`'s `Show` impl
  let erased : Error = timeout
  assert_eq(erased.to_string(), "Request timed out")
  assert_eq("Erased: \{erased}", "Erased: Request timed out")
}
