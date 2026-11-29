// Direct JavaScript `globalThis.fetch` transport (plan 4.6).

///|
/// HTTP transport backed directly by JavaScript's WHATWG `fetch` API.
pub struct JsFetchTransport {
  priv default_headers : @runtime.Headers
  priv credentials : String?
  priv redirect : String
  priv timeout_ms : Int32?
}

///|
/// Construct a `JsFetchTransport`.
///
/// - `default_headers`: optional headers sent on every request unless
///   overridden by the request's own headers (case-insensitive).
/// - `credentials`: optional Fetch `credentials` mode (`"omit"`,
///   `"same-origin"`, or `"include"`).
/// - `redirect`: Fetch `redirect` mode (`"follow"`, `"manual"`, or `"error"`).
///   Defaults to `"follow"`. Note that in browsers, `"manual"` on cross-origin
///   redirects produces an opaque redirect (`status == 0`).
/// - `timeout_ms`: optional per-request timeout in milliseconds using
///   `AbortController` + `setTimeout` (`<= 0` raises `TransportError::Timeout`
///   immediately).
pub fn JsFetchTransport::new(
  default_headers? : @runtime.Headers,
  credentials? : String,
  redirect~ : String = "follow",
  timeout_ms? : Int32,
) -> JsFetchTransport {
  let headers = match default_headers {
    Some(h) => h.copy()
    None => @runtime.Headers::new()
  }
  { default_headers: headers, credentials, redirect, timeout_ms, }
}

///|
fn validate_method(raw : String) -> String raise @runtime.TransportError {
  if !@runtime.is_valid_http_token(raw) {
    raise @runtime.TransportError::Protocol("invalid HTTP method: \{raw}")
  }
  match raw.to_upper() {
    "GET" => "GET"
    "HEAD" => "HEAD"
    "POST" => "POST"
    "PUT" => "PUT"
    "DELETE" => "DELETE"
    "CONNECT" => "CONNECT"
    "OPTIONS" => "OPTIONS"
    "TRACE" => "TRACE"
    "PATCH" => "PATCH"
    _ => raw
  }
}

///|
/// Accept valid absolute `http://` / `https://` URLs or same-origin relative
/// paths starting with `/` (rejecting protocol-relative `//` and `/\`).
fn validate_fetch_url(url : String) -> String raise @runtime.TransportError {
  let len = url.length()
  if len == 0 {
    raise @runtime.TransportError::InvalidUrl("empty URL")
  }
  for i in 0..<len {
    let c = url.code_unit_at(i).to_int()
    if c <= 0x20 || c == 0x7F {
      raise @runtime.TransportError::InvalidUrl(
        "URL contains whitespace or control characters: \{url}",
      )
    }
  }
  if url.has_prefix("/") {
    if url.has_prefix("//") || url.has_prefix("/\\") {
      raise @runtime.TransportError::InvalidUrl(
        "protocol-relative URL not allowed: \{url}",
      )
    }
    return url
  }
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
fn validate_fetch_options(
  credentials : String?,
  redirect : String,
) -> Unit raise @runtime.TransportError {
  match credentials {
    None | Some("omit") | Some("same-origin") | Some("include") => ()
    Some(bad) =>
      raise @runtime.TransportError::Protocol(
        "invalid fetch credentials mode '\{bad}' (expected omit, same-origin, or include)",
      )
  }
  match redirect {
    "follow" | "manual" | "error" => ()
    bad =>
      raise @runtime.TransportError::Protocol(
        "invalid fetch redirect mode '\{bad}' (expected follow, manual, or error)",
      )
  }
}

///|
#external
priv type JsFetchOutcome

///|
extern "js" fn JsFetchOutcome::error_kind(self : JsFetchOutcome) -> Int32 =
  #| (o) => o.errKind

///|
extern "js" fn JsFetchOutcome::error_message(self : JsFetchOutcome) -> String =
  #| (o) => o.errMsg

///|
extern "js" fn JsFetchOutcome::status(self : JsFetchOutcome) -> Int32 =
  #| (o) => o.status

///|
extern "js" fn JsFetchOutcome::header_names(
  self : JsFetchOutcome,
) -> FixedArray[String] =
  #| (o) => o.names

///|
extern "js" fn JsFetchOutcome::header_values(
  self : JsFetchOutcome,
) -> FixedArray[String] =
  #| (o) => o.values

///|
extern "js" fn JsFetchOutcome::body(self : JsFetchOutcome) -> Bytes =
  #| (o) => o.body

///|
extern "js" fn js_fetch_promise(
  url : String,
  http_method : String,
  header_names : FixedArray[String],
  header_values : FixedArray[String],
  has_body : Bool,
  body : Bytes,
  credentials : String,
  redirect : String,
  timeout_ms : Int32,
  parent_signal : @js_async.AbortSignal,
) -> @js_async.Promise[JsFetchOutcome] =
  #| (url, method, hNames, hValues, hasBody, body, credentials, redirect, timeoutMs, parentSignal) => {
  #|   const ok = (status, names, values, bytes) => ({
  #|     errKind: -1, errMsg: "", status, names, values, body: bytes,
  #|   });
  #|   const fail = (errKind, errMsg) => ({
  #|     errKind, errMsg, status: 0, names: [], values: [], body: new Uint8Array(0),
  #|   });
  #|   const fetchFn = globalThis.fetch;
  #|   if (typeof fetchFn !== "function") {
  #|     return Promise.resolve(fail(0, "globalThis.fetch is not available in this JavaScript runtime"));
  #|   }
  #|   let headers;
  #|   try {
  #|     headers = new Headers();
  #|     for (let i = 0; i < hNames.length; i++) {
  #|       headers.append(hNames[i], hValues[i]);
  #|     }
  #|   } catch (e) {
  #|     return Promise.resolve(fail(3, String(e)));
  #|   }
  #|   const init = { method, headers, redirect };
  #|   if (credentials !== "") {
  #|     init.credentials = credentials;
  #|   }
  #|   if (hasBody && method !== "GET" && method !== "HEAD") {
  #|     init.body = body;
  #|   }
  #|   let controller = null;
  #|   let timer = null;
  #|   let timedOut = false;
  #|   let onParentAbort = null;
  #|   if (typeof AbortController === "function") {
  #|     controller = new AbortController();
  #|     init.signal = controller.signal;
  #|     if (parentSignal) {
  #|       if (parentSignal.aborted) {
  #|         controller.abort();
  #|       } else {
  #|         onParentAbort = () => controller.abort();
  #|         parentSignal.addEventListener("abort", onParentAbort, { once: true });
  #|       }
  #|     }
  #|     if (timeoutMs > 0) {
  #|       timer = setTimeout(() => {
  #|         if (!controller.signal.aborted) {
  #|           timedOut = true;
  #|           controller.abort();
  #|         }
  #|       }, timeoutMs);
  #|     }
  #|   }
  #|   const cleanup = () => {
  #|     if (timer !== null) {
  #|       clearTimeout(timer);
  #|       timer = null;
  #|     }
  #|     if (parentSignal && onParentAbort) {
  #|       parentSignal.removeEventListener("abort", onParentAbort);
  #|       onParentAbort = null;
  #|     }
  #|   };
  #|   return Promise.resolve()
  #|     .then(() => fetchFn(url, init))
  #|     .then(async (resp) => {
  #|       if (resp && resp.type === "error") {
  #|         cleanup();
  #|         return fail(0, "fetch returned network error response");
  #|       }
  #|       const buf = await resp.arrayBuffer();
  #|       cleanup();
  #|       const outNames = [];
  #|       const outValues = [];
  #|       const hasGetSetCookie = resp.headers && typeof resp.headers.getSetCookie === "function";
  #|       if (resp.headers && typeof resp.headers.entries === "function") {
  #|         for (const [k, v] of resp.headers.entries()) {
  #|           if (hasGetSetCookie && k.toLowerCase() === "set-cookie") {
  #|             continue;
  #|           }
  #|           outNames.push(k);
  #|           outValues.push(v);
  #|         }
  #|       }
  #|       if (hasGetSetCookie) {
  #|         for (const cookie of resp.headers.getSetCookie()) {
  #|           outNames.push("set-cookie");
  #|           outValues.push(cookie);
  #|         }
  #|       }
  #|       return ok(resp.status | 0, outNames, outValues, new Uint8Array(buf));
  #|     })
  #|     .catch((err) => {
  #|       cleanup();
  #|       if (timedOut) {
  #|         return fail(1, "request timed out");
  #|       }
  #|       if ((parentSignal && parentSignal.aborted) || (err && err.name === "AbortError")) {
  #|         return fail(2, err && err.message ? String(err.message) : String(err));
  #|       }
  #|       return fail(0, err && err.message ? String(err.message) : String(err));
  #|     });
  #| }

///|
/// Merge `defaults` and `req_headers`, validate RFC 9110 names/values, and
/// coalesce repeated `Cookie` headers with `"; "` (RFC 6265) so WHATWG
/// `Headers.append` does not corrupt them with `", "`.
fn merge_headers(
  defaults : @runtime.Headers,
  req_headers : @runtime.Headers,
) -> (FixedArray[String], FixedArray[String]) raise @runtime.TransportError {
  let merged : Array[(String, String)] = []
  let cookies : Array[String] = []
  let push_entry = (name : String, value : String) => {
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
    if name.to_lower() == "cookie" {
      cookies.push(value)
    } else {
      merged.push((name, value))
    }
  }
  for pair in defaults.entries() {
    if !req_headers.contains(pair.0) {
      push_entry(pair.0, pair.1)
    }
  }
  for pair in req_headers.entries() {
    push_entry(pair.0, pair.1)
  }
  if !cookies.is_empty() {
    merged.push(("Cookie", cookies.join("; ")))
  }
  let len = merged.length()
  let names = FixedArray::make(len, "")
  let values = FixedArray::make(len, "")
  for i in 0..<len {
    names[i] = merged[i].0
    values[i] = merged[i].1
  }
  (names, values)
}

///|
pub impl @runtime.Transport for JsFetchTransport with fn send(self, req) {
  let meth = validate_method(req.http_method())
  let url = validate_fetch_url(req.url())
  validate_fetch_options(self.credentials, self.redirect)
  let (h_names, h_values) = merge_headers(self.default_headers, req.headers())
  let (has_body, body_bytes) = match req.body() {
    Some(b) if b.length() > 0 => {
      if meth == "GET" || meth == "HEAD" {
        raise @runtime.TransportError::Protocol(
          "HTTP GET/HEAD requests must not carry a request body",
        )
      }
      (true, b)
    }
    _ => (false, b"")
  }
  let timeout_ms = match self.timeout_ms {
    Some(ms) if ms <= 0 => raise @runtime.TransportError::Timeout
    Some(ms) => ms
    None => 0
  }
  let credentials = self.credentials.unwrap_or("")
  let outcome = @js_async.run_promise(signal => {
    js_fetch_promise(
      url,
      meth,
      h_names,
      h_values,
      has_body,
      body_bytes,
      credentials,
      self.redirect,
      timeout_ms,
      signal,
    )
  }) catch {
    _ => raise @runtime.TransportError::Cancelled
  }
  match outcome.error_kind() {
    -1 => {
      let headers = @runtime.Headers::new()
      let names = outcome.header_names()
      let values = outcome.header_values()
      let count = if names.length() < values.length() {
        names.length()
      } else {
        values.length()
      }
      for i in 0..<count {
        headers.append(names[i], values[i])
      }
      @runtime.Response::new(
        status=outcome.status(),
        headers~,
        body=outcome.body(),
      )
    }
    1 => raise @runtime.TransportError::Timeout
    2 => raise @runtime.TransportError::Cancelled
    3 => raise @runtime.TransportError::Protocol(outcome.error_message())
    _ => raise @runtime.TransportError::Network(outcome.error_message())
  }
}

///|
pub extend JsFetchTransport with @runtime.Transport::{send}

///|
#external
priv type JsFetchStreamOutcome

///|
#external
priv type JsFetchReaderHandle

///|
#external
priv type JsFetchChunkOutcome

///|
extern "js" fn JsFetchStreamOutcome::error_kind(
  self : JsFetchStreamOutcome,
) -> Int32 =
  #| (o) => o.errKind

///|
extern "js" fn JsFetchStreamOutcome::error_message(
  self : JsFetchStreamOutcome,
) -> String =
  #| (o) => o.errMsg

///|
extern "js" fn JsFetchStreamOutcome::status(
  self : JsFetchStreamOutcome,
) -> Int32 =
  #| (o) => o.status

///|
extern "js" fn JsFetchStreamOutcome::header_names(
  self : JsFetchStreamOutcome,
) -> FixedArray[String] =
  #| (o) => o.names

///|
extern "js" fn JsFetchStreamOutcome::header_values(
  self : JsFetchStreamOutcome,
) -> FixedArray[String] =
  #| (o) => o.values

///|
extern "js" fn JsFetchStreamOutcome::reader(
  self : JsFetchStreamOutcome,
) -> JsFetchReaderHandle =
  #| (o) => o.reader

///|
extern "js" fn JsFetchChunkOutcome::kind(self : JsFetchChunkOutcome) -> Int32 =
  #| (o) => o.kind

///|
extern "js" fn JsFetchChunkOutcome::bytes(self : JsFetchChunkOutcome) -> Bytes =
  #| (o) => o.bytes

///|
extern "js" fn JsFetchChunkOutcome::message(
  self : JsFetchChunkOutcome,
) -> String =
  #| (o) => o.msg

///|
extern "js" fn js_fetch_stream_promise(
  url : String,
  http_method : String,
  header_names : FixedArray[String],
  header_values : FixedArray[String],
  has_body : Bool,
  body : Bytes,
  credentials : String,
  redirect : String,
  timeout_ms : Int32,
  parent_signal : @js_async.AbortSignal,
) -> @js_async.Promise[JsFetchStreamOutcome] =
  #| (url, method, hNames, hValues, hasBody, body, credentials, redirect, timeoutMs, parentSignal) => {
  #|   const ok = (status, names, values, reader) => ({
  #|     errKind: -1, errMsg: "", status, names, values, reader,
  #|   });
  #|   const fail = (errKind, errMsg) => ({
  #|     errKind, errMsg, status: 0, names: [], values: [], reader: null,
  #|   });
  #|   const fetchFn = globalThis.fetch;
  #|   if (typeof fetchFn !== "function") {
  #|     return Promise.resolve(fail(0, "globalThis.fetch is not available in this JavaScript runtime"));
  #|   }
  #|   let headers;
  #|   try {
  #|     headers = new Headers();
  #|     for (let i = 0; i < hNames.length; i++) {
  #|       headers.append(hNames[i], hValues[i]);
  #|     }
  #|   } catch (e) {
  #|     return Promise.resolve(fail(3, String(e)));
  #|   }
  #|   const init = { method, headers, redirect };
  #|   if (credentials !== "") init.credentials = credentials;
  #|   if (hasBody && method !== "GET" && method !== "HEAD") init.body = body;
  #|   let controller = null;
  #|   let timer = null;
  #|   let timedOut = false;
  #|   let onParentAbort = null;
  #|   if (typeof AbortController === "function") {
  #|     controller = new AbortController();
  #|     init.signal = controller.signal;
  #|     if (parentSignal) {
  #|       if (parentSignal.aborted) controller.abort();
  #|       else {
  #|         onParentAbort = () => controller.abort();
  #|         parentSignal.addEventListener("abort", onParentAbort, { once: true });
  #|       }
  #|     }
  #|     if (timeoutMs > 0) {
  #|       timer = setTimeout(() => {
  #|         if (!controller.signal.aborted) {
  #|           timedOut = true;
  #|           controller.abort();
  #|         }
  #|       }, timeoutMs);
  #|     }
  #|   }
  #|   const cleanup = () => {
  #|     if (timer !== null) { clearTimeout(timer); timer = null; }
  #|     if (parentSignal && onParentAbort) {
  #|       parentSignal.removeEventListener("abort", onParentAbort);
  #|       onParentAbort = null;
  #|     }
  #|   };
  #|   return Promise.resolve()
  #|     .then(() => fetchFn(url, init))
  #|     .then((resp) => {
  #|       cleanup();
  #|       if (resp && resp.type === "error") {
  #|         return fail(0, "fetch returned network error response");
  #|       }
  #|       const outNames = [];
  #|       const outValues = [];
  #|       const hasGetSetCookie = resp.headers && typeof resp.headers.getSetCookie === "function";
  #|       if (resp.headers && typeof resp.headers.entries === "function") {
  #|         for (const [k, v] of resp.headers.entries()) {
  #|           if (hasGetSetCookie && k.toLowerCase() === "set-cookie") continue;
  #|           outNames.push(k);
  #|           outValues.push(v);
  #|         }
  #|       }
  #|       if (hasGetSetCookie) {
  #|         for (const cookie of resp.headers.getSetCookie()) {
  #|           outNames.push("set-cookie");
  #|           outValues.push(cookie);
  #|         }
  #|       }
  #|       const reader = (resp.body && typeof resp.body.getReader === "function")
  #|         ? resp.body.getReader()
  #|         : null;
  #|       return ok(resp.status | 0, outNames, outValues, { reader, resp, controller, closed: false, fallbackDone: false });
  #|     })
  #|     .catch((err) => {
  #|       cleanup();
  #|       if (timedOut) return fail(1, "request timed out");
  #|       if ((parentSignal && parentSignal.aborted) || (err && err.name === "AbortError")) {
  #|         return fail(2, err && err.message ? String(err.message) : String(err));
  #|       }
  #|       return fail(0, err && err.message ? String(err.message) : String(err));
  #|     });
  #| }

///|
extern "js" fn js_fetch_read_chunk_promise(
  handle : JsFetchReaderHandle,
  parent_signal : @js_async.AbortSignal,
) -> @js_async.Promise[JsFetchChunkOutcome] =
  #| (h, parentSignal) => {
  #|   const empty = new Uint8Array(0);
  #|   const cancelHandle = () => {
  #|     if (!h || h.closed) return;
  #|     h.closed = true;
  #|     if (h.reader && typeof h.reader.cancel === "function") {
  #|       try { h.reader.cancel().catch(() => {}); } catch (_) {}
  #|     }
  #|     if (h.controller) {
  #|       try { h.controller.abort(); } catch (_) {}
  #|     }
  #|   };
  #|   if (!h || h.closed) {
  #|     return Promise.resolve({ kind: 1, bytes: empty, msg: "" });
  #|   }
  #|   if (parentSignal && parentSignal.aborted) {
  #|     cancelHandle();
  #|     return Promise.resolve({ kind: 3, bytes: empty, msg: "cancelled" });
  #|   }
  #|   if (!h.reader) {
  #|     if (h.fallbackDone) return Promise.resolve({ kind: 1, bytes: empty, msg: "" });
  #|     h.fallbackDone = true;
  #|     return h.resp.arrayBuffer().then(
  #|       (buf) => {
  #|         const u8 = new Uint8Array(buf);
  #|         return u8.length > 0 ? { kind: 0, bytes: u8, msg: "" } : { kind: 1, bytes: empty, msg: "" };
  #|       },
  #|       (err) => ({ kind: 2, bytes: empty, msg: err && err.message ? String(err.message) : String(err) }),
  #|     );
  #|   }
  #|   let onAbort = null;
  #|   const cleanupAbort = () => {
  #|     if (parentSignal && onAbort) {
  #|       parentSignal.removeEventListener("abort", onAbort);
  #|       onAbort = null;
  #|     }
  #|   };
  #|   return new Promise((resolve) => {
  #|     let settled = false;
  #|     const done = (out) => {
  #|       if (settled) return;
  #|       settled = true;
  #|       cleanupAbort();
  #|       resolve(out);
  #|     };
  #|     if (parentSignal) {
  #|       onAbort = () => {
  #|         cancelHandle();
  #|         done({ kind: 3, bytes: empty, msg: "cancelled" });
  #|       };
  #|       parentSignal.addEventListener("abort", onAbort, { once: true });
  #|     }
  #|     h.reader.read().then(
  #|       (res) => {
  #|         if (res.done) {
  #|           h.closed = true;
  #|           done({ kind: 1, bytes: empty, msg: "" });
  #|           return;
  #|         }
  #|         const v = res.value;
  #|         const u8 = v instanceof Uint8Array ? v : new Uint8Array(v);
  #|         done({ kind: 0, bytes: u8, msg: "" });
  #|       },
  #|       (err) => {
  #|         h.closed = true;
  #|         if ((parentSignal && parentSignal.aborted) || (err && err.name === "AbortError")) {
  #|           done({ kind: 3, bytes: empty, msg: "cancelled" });
  #|           return;
  #|         }
  #|         done({ kind: 2, bytes: empty, msg: err && err.message ? String(err.message) : String(err) });
  #|       },
  #|     );
  #|   });
  #| }

///|
extern "js" fn js_fetch_close_reader(handle : JsFetchReaderHandle) -> Unit =
  #| (h) => {
  #|   if (!h || h.closed) return;
  #|   h.closed = true;
  #|   if (h.reader && typeof h.reader.cancel === "function") {
  #|     try { h.reader.cancel().catch(() => {}); } catch (_) {}
  #|   }
  #|   if (h.controller) {
  #|     try { h.controller.abort(); } catch (_) {}
  #|   }
  #| }

///|
priv struct JsFetchByteStream {
  handle : JsFetchReaderHandle
}

///|
impl @stream.ByteStream for JsFetchByteStream with fn read(self) {
  while true {
    let outcome = @js_async.run_promise(signal => {
      js_fetch_read_chunk_promise(self.handle, signal)
    }) catch {
      _ => {
        js_fetch_close_reader(self.handle)
        raise @runtime.TransportError::Cancelled
      }
    }
    match outcome.kind() {
      0 => {
        let b = outcome.bytes()
        if b.length() > 0 {
          return Some(b)
        }
      }
      1 => return None
      3 => {
        js_fetch_close_reader(self.handle)
        raise @runtime.TransportError::Cancelled
      }
      _ => {
        js_fetch_close_reader(self.handle)
        raise @runtime.TransportError::Network(outcome.message())
      }
    }
  }
  None
}

///|
impl @stream.ByteStream for JsFetchByteStream with fn close(self) {
  js_fetch_close_reader(self.handle)
}

///|
pub impl @stream.StreamingTransport for JsFetchTransport with fn send_stream(
  self,
  req,
) {
  let meth = validate_method(req.http_method())
  let url = validate_fetch_url(req.url())
  validate_fetch_options(self.credentials, self.redirect)
  let (h_names, h_values) = merge_headers(self.default_headers, req.headers())
  let (has_body, body_bytes) = match req.body() {
    Some(b) if b.length() > 0 => {
      if meth == "GET" || meth == "HEAD" {
        raise @runtime.TransportError::Protocol(
          "HTTP GET/HEAD requests must not carry a request body",
        )
      }
      (true, b)
    }
    _ => (false, b"")
  }
  let timeout_ms = match self.timeout_ms {
    Some(ms) if ms <= 0 => raise @runtime.TransportError::Timeout
    Some(ms) => ms
    None => 0
  }
  let credentials = self.credentials.unwrap_or("")
  let outcome = @js_async.run_promise(signal => {
    js_fetch_stream_promise(
      url,
      meth,
      h_names,
      h_values,
      has_body,
      body_bytes,
      credentials,
      self.redirect,
      timeout_ms,
      signal,
    )
  }) catch {
    _ => raise @runtime.TransportError::Cancelled
  }
  match outcome.error_kind() {
    -1 => {
      let headers = @runtime.Headers::new()
      let names = outcome.header_names()
      let values = outcome.header_values()
      let count = if names.length() < values.length() {
        names.length()
      } else {
        values.length()
      }
      for i in 0..<count {
        headers.append(names[i], values[i])
      }
      let stream : &@stream.ByteStream = (
          { handle: outcome.reader(), } : JsFetchByteStream)
        as &@stream.ByteStream
      @stream.StreamingResponse::new(
        status=outcome.status(),
        headers~,
        body=stream,
      )
    }
    1 => raise @runtime.TransportError::Timeout
    2 => raise @runtime.TransportError::Cancelled
    3 => raise @runtime.TransportError::Protocol(outcome.error_message())
    _ => raise @runtime.TransportError::Network(outcome.error_message())
  }
}

///|
pub extend JsFetchTransport with @stream.StreamingTransport::{send_stream}
