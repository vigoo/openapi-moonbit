// `CoreAsyncTransport`: `@runtime.Transport` implementation over
// `moonbitlang/core/async/http` (plan 4.5).

///|
/// HTTP transport backed by `moonbitlang/core/async/http`.
///
/// Works identically across `native`, `js`, and `wasm` targets.
pub struct CoreAsyncTransport {
  priv client : @http.Client
  priv default_headers : @runtime.Headers
  priv proxy : @http.Proxy?
  priv timeout_ms : Int32?
}

///|
/// Construct a new `CoreAsyncTransport`.
///
/// - `default_headers`: optional headers sent on every request unless
///   overridden by the request's own headers (case-insensitive).
/// - `proxy`: optional HTTP proxy (honored on native/wasm; ignored on JS).
/// - `timeout_ms`: optional per-request timeout in milliseconds (`<= 0` raises
///   `TransportError::Timeout` immediately).
pub fn CoreAsyncTransport::new(
  default_headers? : @runtime.Headers,
  proxy? : @http.Proxy,
  timeout_ms? : Int32,
) -> CoreAsyncTransport {
  let headers = match default_headers {
    Some(h) => h.copy()
    None => @runtime.Headers::new()
  }
  {
    client: @http.Client(headers=Map([])),
    default_headers: headers,
    proxy,
    timeout_ms,
  }
}

///|
/// Release resources held by the underlying HTTP client.
pub fn CoreAsyncTransport::close(self : CoreAsyncTransport) -> Unit {
  self.client.close()
}

///|
fn parse_method(
  raw : String,
) -> @http.RequestMethod raise @runtime.TransportError {
  if !@runtime.is_valid_http_token(raw) {
    raise @runtime.TransportError::Protocol("invalid HTTP method: \{raw}")
  }
  match raw.to_upper() {
    "GET" => @http.RequestMethod::Get
    "HEAD" => @http.RequestMethod::Head
    "POST" => @http.RequestMethod::Post
    "PUT" => @http.RequestMethod::Put
    "DELETE" => @http.RequestMethod::Delete
    "CONNECT" => @http.RequestMethod::Connect
    "OPTIONS" => @http.RequestMethod::Options
    "TRACE" => @http.RequestMethod::Trace
    "PATCH" => @http.RequestMethod::Patch
    _ => @http.RequestMethod::Extension(raw)
  }
}

///|
/// Validate `url` using UTF-16-safe RFC 3986 parsing and return a normalized
/// `http://` or `https://` URL (with lowercase scheme and fragment stripped).
fn validate_http_url(url : String) -> String raise @runtime.TransportError {
  match @runtime.split_absolute_url(url) {
    Some((scheme, authority, path_with_query, _)) =>
      if scheme == "http" || scheme == "https" {
        "\{scheme}://\{authority}\{path_with_query}"
      } else {
        raise @runtime.TransportError::InvalidUrl(
          "unsupported URL scheme '\{scheme}' (expected http or https)",
        )
      }
    None =>
      raise @runtime.TransportError::InvalidUrl("invalid HTTP URL: \{url}")
  }
}

///|
/// Merge `defaults` and `req_headers` (request headers override defaults
/// case-insensitively), validate RFC 9110 names/values, and join repeated
/// header names with `"; "` for `Cookie` and `", "` otherwise.
fn merge_and_validate_headers(
  defaults : @runtime.Headers,
  req_headers : @runtime.Headers,
) -> @http.Headers raise @runtime.TransportError {
  let out : @http.Headers = Map([])
  let add_entry = (name : String, value : String) => {
    if !@runtime.is_valid_http_token(name) {
      raise @runtime.TransportError::Protocol(
        "invalid HTTP header name: \{name}",
      )
    }
    if !@runtime.is_valid_header_value(value) {
      raise @runtime.TransportError::Protocol(
        "invalid HTTP header value for '\{name}'",
      )
    }
    if @runtime.is_hop_by_hop_or_framing_header(name) {
      return
    }
    let key = @http.CaseInsensitiveString(name)
    match out.get(key) {
      None => out[key] = value
      Some(existing) => {
        let sep = if name.to_lower() == "cookie" { "; " } else { ", " }
        out[key] = existing + sep + value
      }
    }
  }
  for pair in defaults.entries() {
    if !req_headers.contains(pair.0) {
      add_entry(pair.0, pair.1)
    }
  }
  for pair in req_headers.entries() {
    add_entry(pair.0, pair.1)
  }
  out
}

///|
fn format_set_cookie(cookie : @http.Cookie) -> String {
  let out = StringBuilder()
  out.write_string(cookie.name)
  out.write_char('=')
  out.write_string(cookie.value)
  match cookie.path {
    Some(p) => {
      out.write_string("; Path=")
      out.write_string(p)
    }
    None => ()
  }
  match cookie.expires_raw {
    Some(e) => {
      out.write_string("; Expires=")
      out.write_string(e)
    }
    None => ()
  }
  match cookie.max_age {
    Some(ma) => {
      out.write_string("; Max-Age=")
      out.write_string(ma.to_string())
    }
    None => ()
  }
  match cookie.domain {
    Some(d) => {
      out.write_string("; Domain=")
      out.write_string(d)
    }
    None => ()
  }
  if cookie.secure {
    out.write_string("; Secure")
  }
  if cookie.http_only {
    out.write_string("; HttpOnly")
  }
  for ext in cookie.extensions {
    out.write_string("; ")
    out.write_string(ext)
  }
  out.to_string()
}

///|
fn from_http_response_header(resp : @http.ResponseHeader) -> @runtime.Headers {
  let out = @runtime.Headers::new()
  let has_parsed_cookies = !resp.cookies.is_empty()
  for k, v in resp.headers {
    if has_parsed_cookies && k.0.to_lower() == "set-cookie" {
      continue
    }
    out.append(k.0, v)
  }
  for cookie in resp.cookies {
    out.append("Set-Cookie", format_set_cookie(cookie))
  }
  out
}

///|
async fn CoreAsyncTransport::send_once(
  self : CoreAsyncTransport,
  meth : @http.RequestMethod,
  url : String,
  extra_headers : @http.Headers,
  body : Bytes?,
) -> @runtime.Response {
  let conn = self.client.request_stream(
    meth,
    url,
    extra_headers~,
    proxy?=self.proxy,
  )
  defer conn.close()
  match body {
    Some(bytes) if bytes.length() > 0 => conn.write(bytes)
    _ => ()
  }
  let resp_header = conn.end_request()
  let resp_body = match meth {
    @http.RequestMethod::Head => b""
    _ => conn.read_all()
  }
  @runtime.Response::new(
    status=resp_header.code,
    headers=from_http_response_header(resp_header),
    body=resp_body,
  )
}

///|
pub impl @runtime.Transport for CoreAsyncTransport with fn send(self, req) {
  let meth = parse_method(req.http_method())
  let url = validate_http_url(req.url())
  let extra_headers = merge_and_validate_headers(
    self.default_headers,
    req.headers(),
  )
  let body = req.body()
  if (meth is @http.RequestMethod::Get || meth is @http.RequestMethod::Head) &&
    body is Some(b) &&
    b.length() > 0 {
    raise @runtime.TransportError::Protocol(
      "HTTP GET/HEAD requests must not carry a request body",
    )
  }
  match self.timeout_ms {
    Some(ms) if ms <= 0 => raise @runtime.TransportError::Timeout
    _ => ()
  }
  try {
    match self.timeout_ms {
      Some(ms) =>
        @async.with_timeout(
          ms,
          () => self.send_once(meth, url, extra_headers, body),
          error=@runtime.TransportError::Timeout,
        )
      None => self.send_once(meth, url, extra_headers, body)
    }
  } catch {
    err => raise classify_http_error(err)
  }
}

///|
pub extend CoreAsyncTransport with @runtime.Transport::{send}

///|
/// Incremental `@stream.ByteStream` backed directly by `@http.ClientConnection`.
priv struct CoreAsyncByteStream {
  conn : @http.ClientConnection
  mut closed : Bool
}

///|
impl @stream.ByteStream for CoreAsyncByteStream with fn read(self) {
  if self.closed {
    return None
  }
  while true {
    let chunk = self.conn.read() catch {
      err => {
        self.closed = true
        self.conn.close()
        raise classify_http_error(err)
      }
    }
    match chunk {
      Some(bytes) => if bytes.length() > 0 { return Some(bytes) }
      None => {
        self.closed = true
        self.conn.close()
        return None
      }
    }
  }
  None
}

///|
impl @stream.ByteStream for CoreAsyncByteStream with fn close(self) {
  if !self.closed {
    self.closed = true
    self.conn.close()
  }
}

///|
async fn CoreAsyncTransport::send_stream_once(
  self : CoreAsyncTransport,
  meth : @http.RequestMethod,
  url : String,
  extra_headers : @http.Headers,
  body : Bytes?,
) -> @stream.StreamingResponse {
  let conn = self.client.request_stream(
    meth,
    url,
    extra_headers~,
    proxy?=self.proxy,
  )
  errdefer conn.close()
  match body {
    Some(bytes) if bytes.length() > 0 => conn.write(bytes)
    _ => ()
  }
  let resp_header = conn.end_request()
  let headers = from_http_response_header(resp_header)
  let stream : &@stream.ByteStream = match meth {
    @http.RequestMethod::Head => {
      conn.close()
      @stream.ChunkedByteStream::from_chunks([]) as &@stream.ByteStream
    }
    _ => ({ conn, closed: false, } : CoreAsyncByteStream) as &@stream.ByteStream
  }
  @stream.StreamingResponse::new(status=resp_header.code, headers~, body=stream)
}

///|
pub impl @stream.StreamingTransport for CoreAsyncTransport with fn send_stream(
  self,
  req,
) {
  let meth = parse_method(req.http_method())
  let url = validate_http_url(req.url())
  let extra_headers = merge_and_validate_headers(
    self.default_headers,
    req.headers(),
  )
  let body = req.body()
  if (meth is @http.RequestMethod::Get || meth is @http.RequestMethod::Head) &&
    body is Some(b) &&
    b.length() > 0 {
    raise @runtime.TransportError::Protocol(
      "HTTP GET/HEAD requests must not carry a request body",
    )
  }
  match self.timeout_ms {
    Some(ms) if ms <= 0 => raise @runtime.TransportError::Timeout
    _ => ()
  }
  try {
    match self.timeout_ms {
      Some(ms) =>
        @async.with_timeout(
          ms,
          () => self.send_stream_once(meth, url, extra_headers, body),
          error=@runtime.TransportError::Timeout,
        )
      None => self.send_stream_once(meth, url, extra_headers, body)
    }
  } catch {
    err => raise classify_http_error(err)
  }
}

///|
pub extend CoreAsyncTransport with @stream.StreamingTransport::{send_stream}
