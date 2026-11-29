// Async `wasi:http@0.3.0` (WASIp3) transport adapter for components built with
// `golemcloud/wit-bindgen` (`wit-bindgen-golem-2.0`).

///|
/// Mirrors `wasi:http/types@0.3.0.scheme`.
#derive(Debug, Eq)
pub(all) enum WasiP3Scheme {
  Http
  Https
  Other(String)
}

///|
/// Mirrors `wasi:http/types@0.3.0.method`.
#derive(Debug, Eq)
pub(all) enum WasiP3Method {
  Get
  Head
  Post
  Put
  Delete
  Connect
  Options
  Trace
  Patch
  Other(String)
}

///|
/// Pre-parsed outgoing request ready to construct a
/// `wasi:http/types@0.3.0.request` via `Request::new(headers, contents, trailers, options)`.
#derive(Debug, Eq)
pub(all) struct WasiP3Request {
  http_method : WasiP3Method
  scheme : WasiP3Scheme
  authority : String
  path_with_query : String
  /// Header entries with raw byte values matching `wasi:http/types@0.3.0.fields`.
  headers : Array[(String, Bytes)]
  /// Optional request payload to stream via `@async-core.Stream::produce`.
  body : Bytes?
  /// Optional `request-options.connect-timeout` in nanoseconds.
  connect_timeout_ns : UInt64?
  /// Optional `request-options.first-byte-timeout` in nanoseconds.
  first_byte_timeout_ns : UInt64?
  /// Optional `request-options.between-bytes-timeout` in nanoseconds.
  between_bytes_timeout_ns : UInt64?
}

///|
/// Buffered response produced after `wasi:http/client@0.3.0.send`,
/// `Response::consume_body`, draining `@async-core.Stream[Byte]`, and awaiting
/// the trailers `@async-core.Future`.
#derive(Debug, Eq)
pub(all) struct WasiP3Response {
  status : UInt16
  headers : Array[(String, Bytes)]
  trailers : Array[(String, Bytes)]
  body : Bytes
}

///|
/// Errors surfaced by a `WasiP3Client` implementation (mapped from
/// `wasi:http/types@0.3.0.error-code`, `header-error`, `request-options-error`,
/// and async stream/future failures).
#derive(Debug, Eq)
pub(all) suberror WasiP3Error {
  InvalidUrl(String)
  Network(String)
  Protocol(String)
  Header(String)
  Timeout(String)
  Cancelled
}

///|
/// Async `wasi:http/client@0.3.0` adapter implemented by a WASIp3 component
/// over its `wit-bindgen`-generated `interface/wasi/http/client`,
/// `interface/wasi/http/types`, and `async-core` packages.
pub(open) trait WasiP3Client {
  async fn send(Self, WasiP3Request) -> WasiP3Response raise WasiP3Error
}

///|
/// Closure-backed `WasiP3Client` for lightweight wiring without defining a
/// nominal wrapper struct.
pub struct WasiP3ClientFn {
  priv send_fn : async (WasiP3Request) -> WasiP3Response raise WasiP3Error
}

///|
pub impl WasiP3Client for WasiP3ClientFn with fn send(self, req) {
  (self.send_fn)(req)
}

///|
pub extend WasiP3ClientFn with WasiP3Client::{send}

///|
/// Async HTTP transport bridging `@runtime.Request`/`@runtime.Response` to a
/// WASIp3 `WasiP3Client`.
pub struct WasiHttpP3Transport[C] {
  priv client : C
  priv default_headers : @runtime.Headers
  priv connect_timeout_ns : UInt64?
  priv first_byte_timeout_ns : UInt64?
  priv between_bytes_timeout_ns : UInt64?
}

///|
fn saturating_ms_to_ns(opt : UInt64?) -> UInt64? {
  match opt {
    Some(ms) =>
      if ms > 18_446_744_073_709UL {
        Some(18_446_744_073_709_551_615UL)
      } else {
        Some(ms * 1_000_000UL)
      }
    None => None
  }
}

///|
/// Construct a `WasiHttpP3Transport` over a `WasiP3Client` implementation.
///
/// Timeouts are specified in milliseconds and saturating-converted to
/// nanoseconds (`wasi:clocks/types@0.3.0.duration`).
pub fn[C] WasiHttpP3Transport::new(
  client : C,
  default_headers? : @runtime.Headers,
  connect_timeout_ms? : UInt64,
  first_byte_timeout_ms? : UInt64,
  between_bytes_timeout_ms? : UInt64,
) -> WasiHttpP3Transport[C] {
  let headers = match default_headers {
    Some(h) => h.copy()
    None => @runtime.Headers::new()
  }
  {
    client,
    default_headers: headers,
    connect_timeout_ns: saturating_ms_to_ns(connect_timeout_ms),
    first_byte_timeout_ns: saturating_ms_to_ns(first_byte_timeout_ms),
    between_bytes_timeout_ns: saturating_ms_to_ns(between_bytes_timeout_ms),
  }
}

///|
/// Construct a `WasiHttpP3Transport` from an async sender closure.
pub fn WasiHttpP3Transport::from_fn(
  send : async (WasiP3Request) -> WasiP3Response raise WasiP3Error,
  default_headers? : @runtime.Headers,
  connect_timeout_ms? : UInt64,
  first_byte_timeout_ms? : UInt64,
  between_bytes_timeout_ms? : UInt64,
) -> WasiHttpP3Transport[WasiP3ClientFn] {
  WasiHttpP3Transport::new(
    { send_fn: send, },
    default_headers?,
    connect_timeout_ms?,
    first_byte_timeout_ms?,
    between_bytes_timeout_ms?,
  )
}

///|
/// Parse an HTTP method string into `WasiP3Method`.
pub fn parse_wasi_p3_method(
  raw : String,
) -> WasiP3Method raise @runtime.TransportError {
  if !@runtime.is_valid_http_token(raw) {
    raise @runtime.TransportError::Protocol("invalid HTTP method: \{raw}")
  }
  match raw.to_upper() {
    "GET" => WasiP3Method::Get
    "HEAD" => WasiP3Method::Head
    "POST" => WasiP3Method::Post
    "PUT" => WasiP3Method::Put
    "DELETE" => WasiP3Method::Delete
    "CONNECT" => WasiP3Method::Connect
    "OPTIONS" => WasiP3Method::Options
    "TRACE" => WasiP3Method::Trace
    "PATCH" => WasiP3Method::Patch
    _ => WasiP3Method::Other(raw)
  }
}

///|
/// Split an absolute `http://` or `https://` URL into
/// `(WasiP3Scheme, authority, path_with_query)` using UTF-16 code-unit indexing.
///
/// Fragments (`#...`) are stripped per RFC 9110; an absent path defaults to
/// `"/"`; a query without a leading slash (`https://host?a=1`) becomes
/// `"/?a=1"`. Userinfo (`user@host`), malformed IPv6 literals, and invalid
/// ports are rejected with `TransportError::InvalidUrl`.
pub fn parse_wasi_p3_url(
  url : String,
) -> (WasiP3Scheme, String, String) raise @runtime.TransportError {
  match @runtime.split_absolute_url(url) {
    Some((scheme_str, authority, path_with_query, _)) => {
      let scheme = match scheme_str {
        "http" => WasiP3Scheme::Http
        "https" => WasiP3Scheme::Https
        _ =>
          raise @runtime.TransportError::InvalidUrl(
            "unsupported URL scheme '\{scheme_str}' (expected http or https)",
          )
      }
      (scheme, authority, path_with_query)
    }
    None =>
      raise @runtime.TransportError::InvalidUrl("invalid HTTP URL: \{url}")
  }
}

///|
fn map_wasi_p3_error(err : WasiP3Error) -> @runtime.TransportError {
  match err {
    WasiP3Error::InvalidUrl(msg) => @runtime.TransportError::InvalidUrl(msg)
    WasiP3Error::Network(msg) => @runtime.TransportError::Network(msg)
    WasiP3Error::Protocol(msg) => @runtime.TransportError::Protocol(msg)
    WasiP3Error::Header(msg) =>
      @runtime.TransportError::Protocol("HTTP header error: \{msg}")
    WasiP3Error::Timeout(_) => @runtime.TransportError::Timeout
    WasiP3Error::Cancelled => @runtime.TransportError::Cancelled
  }
}

///|
/// Asynchronously execute `req` through the underlying `WasiP3Client`.
///
/// Non-UTF-8 `obs-text` bytes in incoming response headers/trailers are decoded
/// lossily via `@runtime.utf8_decode` (`U+FFFD` replacement). Response trailers
/// (when present) are appended to the returned `@runtime.Headers`.
pub impl[C : WasiP3Client] @runtime.Transport for WasiHttpP3Transport[C] with fn send(
  self,
  req,
) {
  let http_method = parse_wasi_p3_method(req.http_method())
  let (scheme, authority, path_with_query) = parse_wasi_p3_url(req.url())
  let body = match req.body() {
    Some(b) if b.length() > 0 => {
      if http_method is WasiP3Method::Get || http_method is WasiP3Method::Head {
        raise @runtime.TransportError::Protocol(
          "HTTP GET/HEAD requests must not carry a request body",
        )
      }
      Some(b)
    }
    _ => None
  }
  let headers : Array[(String, Bytes)] = []
  let push_header = (name : String, value : String) => {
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
    headers.push((name, @runtime.utf8_encode(value)))
  }
  for pair in self.default_headers.entries() {
    if !req.headers().contains(pair.0) {
      push_header(pair.0, pair.1)
    }
  }
  for pair in req.headers().entries() {
    push_header(pair.0, pair.1)
  }
  let p3_req : WasiP3Request = {
    http_method,
    scheme,
    authority,
    path_with_query,
    headers,
    body,
    connect_timeout_ns: self.connect_timeout_ns,
    first_byte_timeout_ns: self.first_byte_timeout_ns,
    between_bytes_timeout_ns: self.between_bytes_timeout_ns,
  }
  let p3_resp = self.client.send(p3_req) catch {
    e => raise map_wasi_p3_error(e)
  }
  let resp_headers = @runtime.Headers::new()
  for pair in p3_resp.headers {
    resp_headers.append(pair.0, @runtime.utf8_decode(pair.1))
  }
  // RFC 9110 §6.5.1: ignore forbidden framing/routing/auth/cookie headers in
  // untrusted HTTP trailers so trailers cannot spoof response metadata.
  for pair in p3_resp.trailers {
    let name = pair.0
    let forbidden = @runtime.is_hop_by_hop_or_framing_header(name) ||
      @runtime.eq_ascii_ignore_case(name, "set-cookie") ||
      @runtime.eq_ascii_ignore_case(name, "content-type") ||
      @runtime.eq_ascii_ignore_case(name, "content-encoding") ||
      @runtime.eq_ascii_ignore_case(name, "content-range") ||
      @runtime.eq_ascii_ignore_case(name, "location") ||
      @runtime.eq_ascii_ignore_case(name, "www-authenticate") ||
      @runtime.eq_ascii_ignore_case(name, "proxy-authenticate") ||
      @runtime.eq_ascii_ignore_case(name, "authorization") ||
      @runtime.eq_ascii_ignore_case(name, "cache-control") ||
      @runtime.eq_ascii_ignore_case(name, "max-forwards") ||
      @runtime.eq_ascii_ignore_case(name, "vary") ||
      @runtime.eq_ascii_ignore_case(name, "age") ||
      @runtime.eq_ascii_ignore_case(name, "expires") ||
      @runtime.eq_ascii_ignore_case(name, "date")
    if !forbidden {
      resp_headers.append(name, @runtime.utf8_decode(pair.1))
    }
  }
  @runtime.Response::new(
    status=p3_resp.status.to_int(),
    headers=resp_headers,
    body=p3_resp.body,
  )
}

///|
pub extend WasiHttpP3Transport with @runtime.Transport::{send}
