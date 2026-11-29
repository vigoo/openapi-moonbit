// Unit tests for composable MiddlewareTransport and RetryTransport.

///|
priv struct TagHeaderMiddleware {
  header : String
  value : String
}

///|
impl @runtime.Middleware for TagHeaderMiddleware with fn handle(self, req, next) {
  let _ = req.with_header(self.header, self.value)
  next(req)
}

///|
async test "RetryTransport retries idempotent 503 with Retry-After and does not retry POST by default" {
  let mock = @testing.MockTransport::new()
  let hdrs429 = @runtime.Headers::of([("Retry-After", "2")])
  let _ = mock
    .push_response(
      @runtime.Response::new(status=429, headers=hdrs429, body=b""),
    )
    .push_error(@runtime.TransportError::Timeout)
    .push_json(status=200, json=@cjson.Json::string("ok"))

  let sleeps : Array[Int32] = []
  let rt = @runtime.RetryTransport::new(
    mock,
    policy={
      ..@runtime.RetryPolicy::default(),
      max_retries: 3,
      base_delay_ms: 100,
      max_delay_ms: 5000,
    },
    sleep_ms=fn(ms) { sleeps.push(ms) },
  )
  let resp = rt.send(
    @runtime.Request::new(
      http_method="GET",
      url="https://api.example.com/items",
    ),
  )
  assert_eq(resp.status(), 200)
  assert_eq(mock.requests().length(), 3)
  // First retry honored Retry-After: 2 (2000ms); second retry used 100 * 2^1 = 200ms
  assert_eq(sleeps, [2000, 200])

  // Non-idempotent POST is NOT retried by default
  let _ = mock.push_response(
    @runtime.Response::new(
      status=503,
      headers=@runtime.Headers::new(),
      body=b"busy",
    ),
  )
  let post_resp = rt.send(
    @runtime.Request::new(
      http_method="POST",
      url="https://api.example.com/items",
    ),
  )
  assert_eq(post_resp.status(), 503)
  assert_eq(mock.requests().length(), 4)
}

///|
async test "MiddlewareTransport executes middleware chain in order" {
  let mock = @testing.MockTransport::new()
  let _ = mock.push_json(status=200, json=@cjson.Json::null())
  let mw1 : TagHeaderMiddleware = { header: "X-Trace", value: "one", }
  let mw2 : TagHeaderMiddleware = { header: "X-Step", value: "two", }
  let wrapped = @runtime.MiddlewareTransport::new(mock, [
    mw1 as &@runtime.Middleware,
  ]).with_middleware(mw2 as &@runtime.Middleware)
  let _ = wrapped.send(
    @runtime.Request::new(http_method="GET", url="https://api.example.com/ping"),
  )
  let sent = mock.requests()[0]
  assert_eq(sent.headers().get("X-Trace"), Some("one"))
  assert_eq(sent.headers().get("X-Step"), Some("two"))
}

///|
test "parse_retry_after_ms rejects trailing garbage even past saturation" {
  assert_eq(@runtime.parse_retry_after_ms("12"), Some(12000))
  assert_eq(@runtime.parse_retry_after_ms("21474840abc"), None)
  assert_eq(@runtime.parse_retry_after_ms("99999999 invalid"), None)
  assert_eq(@runtime.parse_retry_after_ms("99999999"), Some(2147483647))
}
