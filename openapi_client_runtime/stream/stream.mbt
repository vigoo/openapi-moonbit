// Core streaming HTTP contract: `ByteStream`, `StreamingResponse`,
// `StreamingTransport`, `BinaryStream`, and buffered/chunked adapters (plan 7.7).

///|
/// Pull-based async stream of raw response byte chunks.
pub(open) trait ByteStream {
  /// Read the next non-empty chunk, or `None` at clean end-of-stream.
  async fn read(Self) -> Bytes? raise @runtime.TransportError
  /// Release underlying connection/reader resources. Idempotent.
  fn close(Self) -> Unit
}

///|
/// An HTTP response whose body is streamed incrementally via `&ByteStream`.
pub struct StreamingResponse {
  priv status : Int32
  priv headers : @runtime.Headers
  priv body : &ByteStream
}

///|
/// Construct a `StreamingResponse` (defensively copying `headers`).
pub fn StreamingResponse::new(
  status~ : Int32,
  headers~ : @runtime.Headers,
  body~ : &ByteStream,
) -> StreamingResponse {
  { status, headers: headers.copy(), body, }
}

///|
/// HTTP status code of the streaming response.
pub fn StreamingResponse::status(self : StreamingResponse) -> Int32 {
  self.status
}

///|
/// Defensive copy of the response headers.
pub fn StreamingResponse::headers(self : StreamingResponse) -> @runtime.Headers {
  self.headers.copy()
}

///|
/// Underlying pull-based byte stream for the response body.
pub fn StreamingResponse::body(self : StreamingResponse) -> &ByteStream {
  self.body
}

///|
/// Drain all remaining chunks of a `StreamingResponse` into a single `Bytes`
/// buffer and close the stream. When `max_bytes` is provided (`> 0`), raises
/// `TransportError::Protocol` if the total body exceeds `max_bytes`.
pub async fn StreamingResponse::read_all(
  self : StreamingResponse,
  max_bytes? : Int32,
) -> Bytes raise @runtime.TransportError {
  defer self.body.close()
  let buf = Buffer()
  let mut total : Int32 = 0
  while true {
    match self.body.read() {
      Some(chunk) => {
        match max_bytes {
          Some(limit) if limit > 0 && chunk.length() > limit - total =>
            raise @runtime.TransportError::Protocol(
              "streaming response body exceeded max_bytes (\{limit})",
            )
          _ => ()
        }
        total += chunk.length()
        buf.write_bytesview(chunk[:])
      }
      None => break
    }
  }
  buf.to_bytes()
}

///|
/// Close the underlying byte stream and release transport resources. Idempotent.
pub fn StreamingResponse::close(self : StreamingResponse) -> Unit {
  self.body.close()
}

///|
/// Streaming-capable HTTP transport contract (opt-in companion to `@runtime.Transport`).
pub(open) trait StreamingTransport {
  /// Send `req` and return the response status, headers, and incremental body stream.
  async fn send_stream(Self, @runtime.Request) -> StreamingResponse raise @runtime.TransportError
}

///|
/// In-memory chunked `ByteStream` (used by buffered fallback adapters and tests).
pub struct ChunkedByteStream {
  priv chunks : Array[Bytes]
  priv mut index : Int32
  priv mut closed : Bool
}

///|
pub fn ChunkedByteStream::from_chunks(
  chunks : Array[Bytes],
) -> ChunkedByteStream {
  { chunks: chunks.copy(), index: 0, closed: false, }
}

///|
pub fn ChunkedByteStream::from_bytes(data : Bytes) -> ChunkedByteStream {
  let chunks : Array[Bytes] = if data.length() > 0 { [data] } else { [] }
  { chunks, index: 0, closed: false, }
}

///|
pub impl ByteStream for ChunkedByteStream with fn read(self) {
  if self.closed {
    return None
  }
  while self.index < self.chunks.length() {
    let chunk = self.chunks[self.index]
    self.index += 1
    if chunk.length() > 0 {
      return Some(chunk)
    }
  }
  None
}

///|
pub impl ByteStream for ChunkedByteStream with fn close(self) {
  self.closed = true
}

///|
pub extend ChunkedByteStream with ByteStream::{read, close}

///|
/// Adapter exposing any buffered `@runtime.Transport` as a `StreamingTransport`.
pub struct BufferedStreamingTransport[T] {
  priv inner : T
}

///|
pub fn[T] BufferedStreamingTransport::new(
  inner : T,
) -> BufferedStreamingTransport[T] {
  { inner, }
}

///|
pub impl[T : @runtime.Transport] StreamingTransport for BufferedStreamingTransport[
  T,
] with fn send_stream(self, req) {
  let resp = self.inner.send(req)
  let stream = ChunkedByteStream::from_bytes(resp.body())
  StreamingResponse::new(
    status=resp.status(),
    headers=resp.headers(),
    body=stream as &ByteStream,
  )
}

///|
pub extend BufferedStreamingTransport with StreamingTransport::{send_stream}

///|
/// Typed wrapper over `&ByteStream` for chunked binary streaming operations.
pub struct BinaryStream {
  priv body : &ByteStream
}

///|
pub fn BinaryStream::new(body : &ByteStream) -> BinaryStream {
  { body, }
}

///|
pub async fn BinaryStream::next(
  self : BinaryStream,
) -> Bytes? raise @runtime.TransportError {
  self.body.read()
}

///|
pub async fn BinaryStream::read_all(
  self : BinaryStream,
) -> Bytes raise @runtime.TransportError {
  defer self.body.close()
  let buf = Buffer()
  while true {
    match self.body.read() {
      Some(chunk) => buf.write_bytesview(chunk[:])
      None => break
    }
  }
  buf.to_bytes()
}

///|
pub fn BinaryStream::close(self : BinaryStream) -> Unit {
  self.body.close()
}

///|
/// A composable streaming HTTP middleware interceptor.
///
/// Mirrors `@runtime.Middleware` for `StreamingTransport::send_stream`.
/// Middleware implementations that discard a `StreamingResponse` (for example,
/// before retrying a `503` response) MUST call `resp.close()` to avoid leaking
/// underlying connections.
pub(open) trait StreamingMiddleware {
  async fn handle_stream(
    Self,
    @runtime.Request,
    async (@runtime.Request) -> StreamingResponse raise @runtime.TransportError,
  ) -> StreamingResponse raise @runtime.TransportError
}

///|
/// Wraps a transport with ordered `StreamingMiddleware` interceptors for
/// streaming requests while forwarding buffered `@runtime.Transport::send`
/// calls directly to `inner`.
pub struct StreamingMiddlewareTransport[T] {
  priv inner : T
  priv middlewares : Array[&StreamingMiddleware]
}

///|
pub fn[T] StreamingMiddlewareTransport::new(
  inner : T,
  middlewares : Array[&StreamingMiddleware],
) -> StreamingMiddlewareTransport[T] {
  { inner, middlewares: middlewares.copy(), }
}

///|
pub fn[T] StreamingMiddlewareTransport::with_middleware(
  self : StreamingMiddlewareTransport[T],
  mw : &StreamingMiddleware,
) -> StreamingMiddlewareTransport[T] {
  let next = self.middlewares.copy()
  next.push(mw)
  { inner: self.inner, middlewares: next, }
}

///|
async fn[T : StreamingTransport] dispatch_stream_middleware(
  inner : T,
  middlewares : Array[&StreamingMiddleware],
  idx : Int32,
  req : @runtime.Request,
) -> StreamingResponse raise @runtime.TransportError {
  if idx >= middlewares.length() {
    inner.send_stream(req)
  } else {
    let mw = middlewares[idx]
    mw.handle_stream(req, async fn(next_req) raise @runtime.TransportError {
      dispatch_stream_middleware(inner, middlewares, idx + 1, next_req)
    })
  }
}

///|
pub impl[T : @runtime.Transport] @runtime.Transport for StreamingMiddlewareTransport[
  T,
] with fn send(self, req) {
  self.inner.send(req)
}

///|
pub impl[T : StreamingTransport] StreamingTransport for StreamingMiddlewareTransport[
  T,
] with fn send_stream(self, req) {
  dispatch_stream_middleware(self.inner, self.middlewares, 0, req)
}

///|
pub extend StreamingMiddlewareTransport with StreamingTransport::{send_stream}

///|
/// Retry support for `@runtime.RetryTransport[T]` when the underlying transport
/// also implements `StreamingTransport`.
///
/// Retries occur ONLY before a stream is returned to the caller (on initial
/// connection/timeout errors or retryable HTTP status codes). Any retryable
/// `StreamingResponse` is closed before sleeping and retrying; once a
/// non-retryable response stream is returned, mid-stream reads are never
/// retried automatically.
pub impl[T : StreamingTransport] StreamingTransport for @runtime.RetryTransport[
  T,
] with fn send_stream(self, req) {
  let policy = self.policy()
  let can_retry = policy.max_retries > 0 &&
    (
      policy.retry_non_idempotent ||
      @runtime.is_idempotent_method(req.http_method())
    )
  if !can_retry {
    return self.inner().send_stream(req)
  }
  let sleep_ms = self.sleep_ms()
  let jitter = self.jitter()
  let mut attempt : Int32 = 0
  while true {
    let attempt_req = req.clone()
    let res : Result[StreamingResponse, @runtime.TransportError] = Ok(
      self.inner().send_stream(attempt_req),
    ) catch {
      e => Err(e)
    }
    match res {
      Ok(sresp) => {
        if attempt >= policy.max_retries ||
          !policy.retry_statuses.contains(sresp.status()) {
          return sresp
        }
        let retry_after = sresp.headers().get("Retry-After")
        sresp.close()
        let delay = policy.compute_delay_ms(attempt, retry_after, jitter)
        if delay > 0 {
          sleep_ms(delay) catch {
            _ => raise @runtime.TransportError::Cancelled
          }
        }
        attempt += 1
      }
      Err(err) => {
        let retryable = match err {
          @runtime.Network(_) => policy.retry_network_errors
          @runtime.Timeout => policy.retry_timeouts
          @runtime.InvalidUrl(_) | @runtime.Protocol(_) | @runtime.Cancelled =>
            false
        }
        if !retryable || attempt >= policy.max_retries {
          raise err
        }
        let delay = policy.compute_delay_ms(attempt, None, jitter)
        if delay > 0 {
          sleep_ms(delay) catch {
            _ => raise @runtime.TransportError::Cancelled
          }
        }
        attempt += 1
      }
    }
  }
  // Unreachable: loop always returns or raises.
  self.inner().send_stream(req)
}
