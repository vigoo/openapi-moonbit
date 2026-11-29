// Blocking `wasi:http` 0.2.x transport adapter (plan 4.7, Spike C decision).

///|
/// Mirrors `wasi:http/types.scheme`.
#derive(Debug, Eq)
pub(all) enum WasiScheme {
  Http
  Https
  Other(String)
}

///|
/// Mirrors `wasi:http/types.method`.
#derive(Debug, Eq)
pub(all) enum WasiMethod {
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
/// Pre-parsed outgoing request ready to construct a `wasi:http/types.outgoing-request`.
#derive(Debug, Eq)
pub(all) struct WasiRequest {
  http_method : WasiMethod
  scheme : WasiScheme
  authority : String
  path_with_query : String
  /// Header entries with raw byte values matching `wasi:http/types.fields`.
  headers : Array[(String, Bytes)]
  body : Bytes?
  /// Optional `request-options.connect-timeout` in nanoseconds.
  connect_timeout_ns : UInt64?
  /// Optional `request-options.first-byte-timeout` in nanoseconds.
  first_byte_timeout_ns : UInt64?
  /// Optional `request-options.between-bytes-timeout` in nanoseconds.
  between_bytes_timeout_ns : UInt64?
}

///|
/// Buffered response produced after polling `future-incoming-response` and
/// draining `incoming-body.stream().blocking_read(...)`.
#derive(Debug, Eq)
pub(all) struct WasiResponse {
  status : UInt16
  headers : Array[(String, Bytes)]
  body : Bytes
}

///|
/// Errors surfaced by a `WasiOutgoingHandler` implementation.
#derive(Debug, Eq)
pub(all) suberror WasiHttpError {
  InvalidUrl(String)
  Network(String)
  Protocol(String)
  Timeout
  Cancelled
}

///|
/// Blocking `wasi:http/outgoing-handler` adapter implemented by a wasip2 guest
/// over its `wit-bindgen`-generated bindings.
pub(open) trait WasiOutgoingHandler {
  fn handle(Self, WasiRequest) -> WasiResponse raise WasiHttpError
}

///|
/// HTTP transport bridging `@runtime.Request`/`@runtime.Response` to a
/// blocking `WasiOutgoingHandler`.
pub struct WasiHttpTransport[H] {
  priv handler : H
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
/// Construct a `WasiHttpTransport`.
///
/// Timeouts are specified in milliseconds and saturating-converted to
/// nanoseconds for `wasi:http/types.request-options`.
pub fn[H] WasiHttpTransport::new(
  handler : H,
  default_headers? : @runtime.Headers,
  connect_timeout_ms? : UInt64,
  first_byte_timeout_ms? : UInt64,
  between_bytes_timeout_ms? : UInt64,
) -> WasiHttpTransport[H] {
  let headers = match default_headers {
    Some(h) => h.copy()
    None => @runtime.Headers::new()
  }
  {
    handler,
    default_headers: headers,
    connect_timeout_ns: saturating_ms_to_ns(connect_timeout_ms),
    first_byte_timeout_ns: saturating_ms_to_ns(first_byte_timeout_ms),
    between_bytes_timeout_ns: saturating_ms_to_ns(between_bytes_timeout_ms),
  }
}

///|
/// Parse an HTTP method string into `WasiMethod`.
pub fn parse_wasi_method(
  raw : String,
) -> WasiMethod raise @runtime.TransportError {
  if !@runtime.is_valid_http_token(raw) {
    raise @runtime.TransportError::Protocol("invalid HTTP method: \{raw}")
  }
  match raw.to_upper() {
    "GET" => WasiMethod::Get
    "HEAD" => WasiMethod::Head
    "POST" => WasiMethod::Post
    "PUT" => WasiMethod::Put
    "DELETE" => WasiMethod::Delete
    "CONNECT" => WasiMethod::Connect
    "OPTIONS" => WasiMethod::Options
    "TRACE" => WasiMethod::Trace
    "PATCH" => WasiMethod::Patch
    _ => WasiMethod::Other(raw)
  }
}

///|
/// Split an absolute `http://` or `https://` URL into
/// `(WasiScheme, authority, path_with_query)` using UTF-16 code-unit indexing.
///
/// Fragments (`#...`) are stripped per RFC 9110; an absent path defaults to
/// `"/"`; a query without a leading slash (`https://host?a=1`) becomes
/// `"/?a=1"`. Userinfo (`user@host`), malformed IPv6 literals, and invalid
/// ports are rejected with `TransportError::InvalidUrl`.
pub fn parse_wasi_url(
  url : String,
) -> (WasiScheme, String, String) raise @runtime.TransportError {
  match @runtime.split_absolute_url(url) {
    Some((scheme_str, authority, path_with_query, _)) => {
      let scheme = match scheme_str {
        "http" => WasiScheme::Http
        "https" => WasiScheme::Https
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
fn map_wasi_error(err : WasiHttpError) -> @runtime.TransportError {
  match err {
    WasiHttpError::InvalidUrl(msg) => @runtime.TransportError::InvalidUrl(msg)
    WasiHttpError::Network(msg) => @runtime.TransportError::Network(msg)
    WasiHttpError::Protocol(msg) => @runtime.TransportError::Protocol(msg)
    WasiHttpError::Timeout => @runtime.TransportError::Timeout
    WasiHttpError::Cancelled => @runtime.TransportError::Cancelled
  }
}

///|
/// Synchronously execute `req` through the underlying `WasiOutgoingHandler`.
///
/// Non-UTF-8 `obs-text` bytes in incoming WASI response header values are
/// decoded lossily via `@runtime.utf8_decode` (`U+FFFD` replacement).
pub fn[H : WasiOutgoingHandler] WasiHttpTransport::send_sync(
  self : WasiHttpTransport[H],
  req : @runtime.Request,
) -> @runtime.Response raise @runtime.TransportError {
  let http_method = parse_wasi_method(req.http_method())
  let (scheme, authority, path_with_query) = parse_wasi_url(req.url())
  let body = match req.body() {
    Some(b) if b.length() > 0 => {
      if http_method is WasiMethod::Get || http_method is WasiMethod::Head {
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
  let wasi_req : WasiRequest = {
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
  let wasi_resp = self.handler.handle(wasi_req) catch {
    e => raise map_wasi_error(e)
  }
  let resp_headers = @runtime.Headers::new()
  for pair in wasi_resp.headers {
    resp_headers.append(pair.0, @runtime.utf8_decode(pair.1))
  }
  @runtime.Response::new(
    status=wasi_resp.status.to_int(),
    headers=resp_headers,
    body=wasi_resp.body,
  )
}

///|
#warnings("-unused_async")
pub impl[H : WasiOutgoingHandler] @runtime.Transport for WasiHttpTransport[H] with fn send(
  self,
  req,
) {
  self.send_sync(req)
}

///|
pub extend WasiHttpTransport with @runtime.Transport::{send}
