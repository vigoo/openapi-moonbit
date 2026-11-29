// Composable sans-IO HTTP transport middleware and retry/backoff wrapper.

///|
/// A composable HTTP middleware interceptor.
///
/// Implementations inspect or transform the outgoing `Request`, invoke
/// `next(req)` (zero, one, or multiple times — e.g. for retries, caching,
/// auth refresh, or request tracing), and return or transform the `Response`.
pub(open) trait Middleware {
  async fn handle(
    Self,
    Request,
    async (Request) -> Response raise TransportError,
  ) -> Response raise TransportError
}

///|
/// Wraps any `Transport` with an ordered chain of `Middleware` interceptors.
/// Middlewares run in list order on the way out (`middlewares[0]` is outermost)
/// and reverse order on the way back.
pub struct MiddlewareTransport[T] {
  priv inner : T
  priv middlewares : Array[&Middleware]
}

///|
/// Wrap `inner` with an ordered list of middleware interceptors (`middlewares[0]` is outermost).
pub fn[T] MiddlewareTransport::new(
  inner : T,
  middlewares : Array[&Middleware],
) -> MiddlewareTransport[T] {
  { inner, middlewares: middlewares.copy(), }
}

///|
/// Return the underlying wrapped transport.
pub fn[T] MiddlewareTransport::inner(self : MiddlewareTransport[T]) -> T {
  self.inner
}

///|
/// Return a defensive copy of the configured middleware chain.
pub fn[T] MiddlewareTransport::middlewares(
  self : MiddlewareTransport[T],
) -> Array[&Middleware] {
  self.middlewares.copy()
}

///|
/// Return a new `MiddlewareTransport` with `mw` appended to the end of the chain.
pub fn[T] MiddlewareTransport::with_middleware(
  self : MiddlewareTransport[T],
  mw : &Middleware,
) -> MiddlewareTransport[T] {
  let next = self.middlewares.copy()
  next.push(mw)
  { inner: self.inner, middlewares: next, }
}

///|
async fn[T : Transport] dispatch_middleware(
  inner : T,
  middlewares : Array[&Middleware],
  idx : Int32,
  req : Request,
) -> Response raise TransportError {
  if idx >= middlewares.length() {
    inner.send(req)
  } else {
    let mw = middlewares[idx]
    mw.handle(req, async fn(next_req) raise TransportError {
      dispatch_middleware(inner, middlewares, idx + 1, next_req)
    })
  }
}

///|
pub impl[T : Transport] Transport for MiddlewareTransport[T] with fn send(
  self,
  req,
) {
  dispatch_middleware(self.inner, self.middlewares, 0, req)
}

///|
pub extend MiddlewareTransport with Transport::{send}

///|
/// Policy controlling automatic HTTP retries in `RetryMiddleware` /
/// `RetryTransport`.
///
/// Safe by default:
/// - Retries only RFC 9110 idempotent methods (`GET`, `HEAD`, `OPTIONS`,
///   `PUT`, `DELETE`, `TRACE`) unless `retry_non_idempotent = true`.
/// - Retries status codes `[408, 429, 500, 502, 503, 504]` plus `Network`
///   and `Timeout` transport errors (never `Cancelled`, `InvalidUrl`, or
///   `Protocol`).
/// - Honors `Retry-After` delay-seconds headers (clamped to `max_delay_ms`).
#derive(Debug, Eq)
pub(all) struct RetryPolicy {
  /// Maximum number of retries after the initial attempt (`0` disables retries).
  max_retries : Int32
  /// Initial backoff delay in milliseconds (doubled per retry attempt).
  base_delay_ms : Int32
  /// Upper bound on backoff delay (and `Retry-After` clamping) in milliseconds.
  max_delay_ms : Int32
  /// HTTP status codes eligible for retry.
  retry_statuses : Array[Int32]
  /// Whether to retry `TransportError::Network(_)`.
  retry_network_errors : Bool
  /// Whether to retry `TransportError::Timeout`.
  retry_timeouts : Bool
  /// Whether to allow retrying non-idempotent methods (`POST`, `PATCH`).
  retry_non_idempotent : Bool
  /// Whether to honor numeric `Retry-After` response headers.
  respect_retry_after : Bool
}

///|
/// Default safe retry policy: up to 3 retries on idempotent methods with
/// exponential backoff (`200ms` base, `10s` cap) and `Retry-After` support.
pub fn RetryPolicy::default() -> RetryPolicy {
  {
    max_retries: 3,
    base_delay_ms: 200,
    max_delay_ms: 10000,
    retry_statuses: [408, 429, 500, 502, 503, 504],
    retry_network_errors: true,
    retry_timeouts: true,
    retry_non_idempotent: false,
    respect_retry_after: true,
  }
}

///|
/// Whether `http_method` is an RFC 9110 §9.2.2 idempotent method.
pub fn is_idempotent_method(http_method : String) -> Bool {
  eq_ascii_ignore_case(http_method, "GET") ||
  eq_ascii_ignore_case(http_method, "HEAD") ||
  eq_ascii_ignore_case(http_method, "OPTIONS") ||
  eq_ascii_ignore_case(http_method, "PUT") ||
  eq_ascii_ignore_case(http_method, "DELETE") ||
  eq_ascii_ignore_case(http_method, "TRACE")
}

///|
/// Parse an RFC 9110 §10.2.3 numeric `Retry-After` delay-seconds header into
/// milliseconds (saturating at `Int32::MAX`). Returns `None` for empty,
/// negative, or non-integer values.
pub fn parse_retry_after_ms(header_value : String) -> Int32? {
  let trimmed = header_value.trim().to_owned()
  if trimmed.is_empty() {
    return None
  }
  let mut secs : Int64 = 0L
  let mut saturated = false
  for i in 0..<trimmed.length() {
    let c = trimmed.code_unit_at(i).to_int()
    if c < 0x30 || c > 0x39 {
      return None
    }
    if !saturated {
      let d = (c - 0x30).to_int64()
      if secs > 2147483L {
        saturated = true
      } else {
        secs = secs * 10L + d
      }
    }
  }
  if saturated {
    return Some(2147483647)
  }
  let ms = secs * 1000L
  if ms > 2147483647L {
    Some(2147483647)
  } else {
    Some(ms.to_int())
  }
}

///|
/// Compute the retry delay in milliseconds for zero-based `attempt`, honoring
/// an optional `Retry-After` header and optional `jitter` function.
pub fn RetryPolicy::compute_delay_ms(
  self : RetryPolicy,
  attempt : Int32,
  retry_after_hdr : String?,
  jitter : ((Int32) -> Int32)?,
) -> Int32 {
  let cap = if self.max_delay_ms < 0 { 0 } else { self.max_delay_ms }
  if self.respect_retry_after {
    match retry_after_hdr {
      Some(hdr) =>
        match parse_retry_after_ms(hdr) {
          Some(ms) => return if ms > cap { cap } else { ms }
          None => ()
        }
      None => ()
    }
  }
  let mut delay : Int64 = if self.base_delay_ms < 0 {
    0L
  } else {
    self.base_delay_ms.to_int64()
  }
  let cap64 = cap.to_int64()
  for _ in 0..<attempt {
    if delay >= cap64 {
      delay = cap64
      break
    }
    delay = delay * 2L
  }
  if delay > cap64 {
    delay = cap64
  }
  let base_ms = delay.to_int()
  match jitter {
    Some(f) => {
      let j = f(base_ms)
      if j < 0 {
        0
      } else if j > cap {
        cap
      } else {
        j
      }
    }
    None => base_ms
  }
}

///|
/// Sans-IO retry middleware using a caller-supplied async `sleep_ms` function
/// (e.g. `@async.sleep` on native/JS, or a deterministic no-op/recorder in
/// tests) and an optional `jitter` function `(base_delay_ms) -> actual_delay_ms`.
pub struct RetryMiddleware {
  priv policy : RetryPolicy
  priv sleep_ms : async (Int32) -> Unit
  priv jitter : ((Int32) -> Int32)?
}

///|
/// Create a `RetryMiddleware` with the given `policy`, async `sleep_ms` timer,
/// and optional `jitter` transform `(base_delay_ms) -> actual_delay_ms`.
pub fn RetryMiddleware::new(
  policy~ : RetryPolicy = RetryPolicy::default(),
  sleep_ms~ : async (Int32) -> Unit,
  jitter? : (Int32) -> Int32,
) -> RetryMiddleware {
  { policy, sleep_ms, jitter, }
}

///|
pub impl Middleware for RetryMiddleware with fn handle(self, req, next) {
  let can_retry = self.policy.max_retries > 0 &&
    (
      self.policy.retry_non_idempotent ||
      is_idempotent_method(req.http_method())
    )
  if !can_retry {
    return next(req)
  }
  let mut attempt : Int32 = 0
  while true {
    let attempt_req = req.clone()
    let res : Result[Response, TransportError] = Ok(next(attempt_req)) catch {
      e => Err(e)
    }
    match res {
      Ok(resp) => {
        if attempt >= self.policy.max_retries ||
          !self.policy.retry_statuses.contains(resp.status()) {
          return resp
        }
        let delay = self.policy.compute_delay_ms(
          attempt,
          resp.headers().get("Retry-After"),
          self.jitter,
        )
        if delay > 0 {
          (self.sleep_ms)(delay) catch {
            _ => raise TransportError::Cancelled
          }
        }
        attempt += 1
      }
      Err(err) => {
        let retryable = match err {
          Network(_) => self.policy.retry_network_errors
          Timeout => self.policy.retry_timeouts
          InvalidUrl(_) | Protocol(_) | Cancelled => false
        }
        if !retryable || attempt >= self.policy.max_retries {
          raise err
        }
        let delay = self.policy.compute_delay_ms(attempt, None, self.jitter)
        if delay > 0 {
          (self.sleep_ms)(delay) catch {
            _ => raise TransportError::Cancelled
          }
        }
        attempt += 1
      }
    }
  }
  // Unreachable: loop always returns or raises.
  next(req)
}

///|
pub extend RetryMiddleware with Middleware::{handle}

///|
/// Convenience `Transport` wrapper that applies `RetryMiddleware` directly
/// around any underlying `T : Transport`.
///
/// When `T` also implements `@stream.StreamingTransport`, `RetryTransport[T]`
/// implements `@stream.StreamingTransport` as well (retrying only before
/// returning a response stream and closing discarded retryable responses).
pub struct RetryTransport[T] {
  priv inner : T
  priv mw : RetryMiddleware
  priv wrapped : MiddlewareTransport[T]
}

///|
/// Wrap `inner` with automatic retries controlled by `policy`, `sleep_ms`, and optional `jitter`.
pub fn[T] RetryTransport::new(
  inner : T,
  policy~ : RetryPolicy = RetryPolicy::default(),
  sleep_ms~ : async (Int32) -> Unit,
  jitter? : (Int32) -> Int32,
) -> RetryTransport[T] {
  let mw = RetryMiddleware::new(policy~, sleep_ms~, jitter?)
  { inner, mw, wrapped: MiddlewareTransport::new(inner, [mw as &Middleware]), }
}

///|
/// Return the underlying wrapped transport.
pub fn[T] RetryTransport::inner(self : RetryTransport[T]) -> T {
  self.inner
}

///|
/// Return the configured `RetryPolicy`.
pub fn[T] RetryTransport::policy(self : RetryTransport[T]) -> RetryPolicy {
  self.mw.policy
}

///|
/// Return the configured async sleep callback.
pub fn[T] RetryTransport::sleep_ms(
  self : RetryTransport[T],
) -> async (Int32) -> Unit {
  self.mw.sleep_ms
}

///|
/// Return the optional jitter function, if configured.
pub fn[T] RetryTransport::jitter(
  self : RetryTransport[T],
) -> ((Int32) -> Int32)? {
  self.mw.jitter
}

///|
pub impl[T : Transport] Transport for RetryTransport[T] with fn send(self, req) {
  self.wrapped.send(req)
}

///|
pub extend RetryTransport with Transport::{send}
