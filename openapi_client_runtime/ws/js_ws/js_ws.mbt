// `JsWsDialer` and `JsWsConn` over JavaScript's WHATWG `globalThis.WebSocket`
// API (browsers, Node.js 22+, Deno, Bun, Cloudflare Workers).

///|
/// How `JsWsDialer` handles non-reserved HTTP upgrade headers.
///
/// The WHATWG browser `WebSocket` constructor does not allow arbitrary custom
/// HTTP headers (such as `Authorization`); Node.js 22+ / undici / Bun accept
/// an options object `{ protocols, headers }`.
#derive(Debug, Eq)
pub(all) enum JsWsHeaderMode {
  /// Omit custom headers and call standard `new WebSocket(url, protocols)`
  /// (safe across browsers, Deno, Bun, and Node.js).
  Ignore
  /// Pass `{ protocols, headers }` as the second argument when custom headers
  /// are present (supported by Node.js 22+ / undici / Bun; throws in browsers).
  NodeOptions
  /// Fail with `WsError::ConnectFailed` if any non-reserved custom headers are
  /// supplied.
  Reject
}

///|
/// WebSocket dialer backed by JavaScript's `globalThis.WebSocket`.
pub struct JsWsDialer {
  priv default_headers : @runtime.Headers
  priv header_mode : JsWsHeaderMode
  priv connect_timeout_ms : Int32?
}

///|
/// Construct a `JsWsDialer`.
///
/// - `default_headers`: optional headers merged into every handshake unless
///   overridden by per-dial headers (case-insensitive).
/// - `header_mode`: how to handle non-reserved custom HTTP headers (defaults to
///   `JsWsHeaderMode::Reject` so `Authorization`/`Cookie` headers are never
///   silently dropped; opt into `Ignore` for unauthenticated browser sockets or
///   `NodeOptions` on Node/Deno/Bun).
/// - `connect_timeout_ms`: optional handshake timeout in milliseconds (`<= 0`
///   fails immediately with `WsError::ConnectFailed`).
pub fn JsWsDialer::new(
  default_headers? : @runtime.Headers,
  header_mode~ : JsWsHeaderMode = Reject,
  connect_timeout_ms? : Int32,
) -> JsWsDialer {
  let headers = match default_headers {
    Some(h) => h.copy()
    None => @runtime.Headers::new()
  }
  { default_headers: headers, header_mode, connect_timeout_ms, }
}

///|
#external
priv type JsWsHandle

///|
#external
priv type JsWsDialOutcome

///|
#external
priv type JsWsRecvOutcome

///|
#external
priv type JsWsOpOutcome

///|
/// Open WebSocket connection backed by a JavaScript `WebSocket` instance.
pub struct JsWsConn {
  priv handle : JsWsHandle
}

///|
/// Negotiated subprotocol reported by `ws.protocol` (empty string if none).
pub fn JsWsConn::protocol(self : JsWsConn) -> String {
  js_ws_protocol(self.handle)
}

///|
/// Resolved WebSocket URL reported by `ws.url`.
pub fn JsWsConn::url(self : JsWsConn) -> String {
  js_ws_url(self.handle)
}

///|
extern "js" fn JsWsDialOutcome::error_kind(self : JsWsDialOutcome) -> Int32 =
  #| (o) => o.errKind

///|
extern "js" fn JsWsDialOutcome::error_message(self : JsWsDialOutcome) -> String =
  #| (o) => o.errMsg

///|
extern "js" fn JsWsDialOutcome::handle(self : JsWsDialOutcome) -> JsWsHandle =
  #| (o) => o.handle

///|
extern "js" fn JsWsRecvOutcome::kind(self : JsWsRecvOutcome) -> Int32 =
  #| (o) => o.kind

///|
extern "js" fn JsWsRecvOutcome::text(self : JsWsRecvOutcome) -> String =
  #| (o) => o.text

///|
extern "js" fn JsWsRecvOutcome::bytes(self : JsWsRecvOutcome) -> Bytes =
  #| (o) => o.bytes

///|
extern "js" fn JsWsRecvOutcome::code(self : JsWsRecvOutcome) -> Int32 =
  #| (o) => o.code

///|
extern "js" fn JsWsRecvOutcome::reason(self : JsWsRecvOutcome) -> String =
  #| (o) => o.reason

///|
extern "js" fn JsWsOpOutcome::kind(self : JsWsOpOutcome) -> Int32 =
  #| (o) => o.kind

///|
extern "js" fn JsWsOpOutcome::code(self : JsWsOpOutcome) -> Int32 =
  #| (o) => o.code

///|
extern "js" fn JsWsOpOutcome::message(self : JsWsOpOutcome) -> String =
  #| (o) => o.msg

///|
extern "js" fn js_ws_protocol(handle : JsWsHandle) -> String =
  #| (h) => (h && h.ws && typeof h.ws.protocol === "string") ? h.ws.protocol : ""

///|
extern "js" fn js_ws_url(handle : JsWsHandle) -> String =
  #| (h) => (h && h.ws && typeof h.ws.url === "string") ? h.ws.url : ""

///|
extern "js" fn js_ws_dial_promise(
  url : String,
  protocols : FixedArray[String],
  header_names : FixedArray[String],
  header_values : FixedArray[String],
  use_node_options : Bool,
  timeout_ms : Int32,
  parent_signal : @js_async.AbortSignal,
) -> @js_async.Promise[JsWsDialOutcome] =
  #| (url, protocols, hNames, hValues, useNodeOptions, timeoutMs, parentSignal) => {
  #|   const ok = (handle) => ({ errKind: -1, errMsg: "", handle });
  #|   const fail = (errKind, errMsg) => ({ errKind, errMsg, handle: null });
  #|   const WS = globalThis.WebSocket;
  #|   if (typeof WS !== "function") {
  #|     return Promise.resolve(fail(0, "globalThis.WebSocket is not available in this JavaScript runtime"));
  #|   }
  #|   if (parentSignal && parentSignal.aborted) {
  #|     return Promise.resolve(fail(4, "WebSocket dial cancelled"));
  #|   }
  #|   let ws;
  #|   try {
  #|     const protoList = Array.from(protocols);
  #|     if (useNodeOptions && hNames.length > 0) {
  #|       const headers = Object.create(null);
  #|       for (let i = 0; i < hNames.length; i++) {
  #|         headers[hNames[i]] = hValues[i];
  #|       }
  #|       const opts = protoList.length > 0 ? { protocols: protoList, headers } : { headers };
  #|       ws = new WS(url, opts);
  #|     } else if (protoList.length > 0) {
  #|       ws = new WS(url, protoList);
  #|     } else {
  #|       ws = new WS(url);
  #|     }
  #|     ws.binaryType = "arraybuffer";
  #|   } catch (e) {
  #|     return Promise.resolve(fail(0, e && e.message ? String(e.message) : String(e)));
  #|   }
  #|   const emptyBytes = new Uint8Array(0);
  #|   const MAX_QUEUE_SIZE = 4096;
  #|   const state = {
  #|     ws,
  #|     queue: [],
  #|     queueHead: 0,
  #|     waiters: [],
  #|     pendingBlobs: 0,
  #|     blobChain: Promise.resolve(),
  #|     closed: false,
  #|     localClosed: false,
  #|     closeReported: false,
  #|     wasClean: false,
  #|     closeCode: 1005,
  #|     closeReason: "",
  #|     lastError: "",
  #|   };
  #|   const queueLen = () => state.queue.length - state.queueHead;
  #|   const dequeueFrame = () => {
  #|     const item = state.queue[state.queueHead++];
  #|     if (state.queueHead >= 256 && state.queueHead * 2 >= state.queue.length) {
  #|       state.queue = state.queue.slice(state.queueHead);
  #|       state.queueHead = 0;
  #|     }
  #|     return item;
  #|   };
  #|   const makeCloseOutcome = () => {
  #|     if (state.closeReported || state.localClosed) {
  #|       state.closeReported = true;
  #|       return { kind: 2, text: "", bytes: emptyBytes, code: 1000, reason: "" };
  #|     }
  #|     state.closeReported = true;
  #|     if (state.closeCode === 1000 || (state.closeCode === 1005 && state.wasClean)) {
  #|       return { kind: 2, text: "", bytes: emptyBytes, code: state.closeCode, reason: state.closeReason };
  #|     }
  #|     const reason = state.closeReason !== "" ? state.closeReason : state.lastError;
  #|     return { kind: 3, text: "", bytes: emptyBytes, code: state.closeCode, reason };
  #|   };
  #|   const flushWaitersIfClosed = () => {
  #|     if (!(state.closed || state.localClosed) || state.pendingBlobs > 0 || queueLen() > 0) {
  #|       return;
  #|     }
  #|     while (state.waiters.length > 0) {
  #|       const w = state.waiters.shift();
  #|       w.cleanup();
  #|       w.resolve(makeCloseOutcome());
  #|     }
  #|   };
  #|   const enqueueFrame = (item) => {
  #|     if (state.waiters.length > 0) {
  #|       const w = state.waiters.shift();
  #|       w.cleanup();
  #|       w.resolve(item);
  #|     } else if (queueLen() >= MAX_QUEUE_SIZE) {
  #|       state.closed = true;
  #|       state.closeCode = 1009;
  #|       state.closeReason = "WebSocket incoming frame queue exceeded limit";
  #|       removeConnListeners();
  #|       try { ws.close(1000, "receive queue full"); } catch (_) {}
  #|       flushWaitersIfClosed();
  #|     } else {
  #|       state.queue.push(item);
  #|     }
  #|   };
  #|   const enqueueAfterPending = (item) => {
  #|     state.pendingBlobs += 1;
  #|     state.blobChain = state.blobChain.then(() => {
  #|       enqueueFrame(item);
  #|       state.pendingBlobs -= 1;
  #|       flushWaitersIfClosed();
  #|     });
  #|   };
  #|   const onMessage = (ev) => {
  #|     const data = ev ? ev.data : undefined;
  #|     if (typeof data === "string") {
  #|       const item = { kind: 0, text: data, bytes: emptyBytes, code: 0, reason: "" };
  #|       if (state.pendingBlobs === 0) {
  #|         enqueueFrame(item);
  #|       } else {
  #|         enqueueAfterPending(item);
  #|       }
  #|       return;
  #|     }
  #|     if (data instanceof ArrayBuffer) {
  #|       const item = { kind: 1, text: "", bytes: new Uint8Array(data), code: 0, reason: "" };
  #|       if (state.pendingBlobs === 0) {
  #|         enqueueFrame(item);
  #|       } else {
  #|         enqueueAfterPending(item);
  #|       }
  #|       return;
  #|     }
  #|     if (ArrayBuffer.isView(data)) {
  #|       const copy = new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
  #|       const item = { kind: 1, text: "", bytes: new Uint8Array(copy), code: 0, reason: "" };
  #|       if (state.pendingBlobs === 0) {
  #|         enqueueFrame(item);
  #|       } else {
  #|         enqueueAfterPending(item);
  #|       }
  #|       return;
  #|     }
  #|     if (data && typeof data.arrayBuffer === "function") {
  #|       state.pendingBlobs += 1;
  #|       state.blobChain = state.blobChain.then(
  #|         () => data.arrayBuffer(),
  #|         () => data.arrayBuffer(),
  #|       ).then(
  #|         (buf) => {
  #|           enqueueFrame({ kind: 1, text: "", bytes: new Uint8Array(buf), code: 0, reason: "" });
  #|         },
  #|         (err) => {
  #|           const msg = err && err.message ? String(err.message) : String(err);
  #|           state.lastError = msg;
  #|           enqueueFrame({ kind: 3, text: "", bytes: emptyBytes, code: 1006, reason: msg });
  #|         },
  #|       ).then(() => {
  #|         state.pendingBlobs -= 1;
  #|         flushWaitersIfClosed();
  #|       });
  #|     }
  #|   };
  #|   const onError = (ev) => {
  #|     const msg = (ev && ev.message) ? String(ev.message)
  #|       : (ev && ev.error && ev.error.message) ? String(ev.error.message)
  #|       : "WebSocket error";
  #|     state.lastError = msg;
  #|   };
  #|   const removeConnListeners = () => {
  #|     ws.removeEventListener("message", onMessage);
  #|     ws.removeEventListener("error", onError);
  #|     ws.removeEventListener("close", onClose);
  #|   };
  #|   const onClose = (ev) => {
  #|     state.closed = true;
  #|     state.wasClean = !!(ev && ev.wasClean);
  #|     state.closeCode = (ev && typeof ev.code === "number") ? (ev.code | 0) : 1006;
  #|     state.closeReason = (ev && typeof ev.reason === "string") ? ev.reason : "";
  #|     removeConnListeners();
  #|     flushWaitersIfClosed();
  #|   };
  #|   ws.addEventListener("message", onMessage);
  #|   ws.addEventListener("error", onError);
  #|   ws.addEventListener("close", onClose);
  #|   state.queueLen = queueLen;
  #|   state.dequeueFrame = dequeueFrame;
  #|   state.makeCloseOutcome = makeCloseOutcome;
  #|   state.flushWaitersIfClosed = flushWaitersIfClosed;
  #|   return new Promise((resolve) => {
  #|     let settled = false;
  #|     let timer = null;
  #|     let onParentAbort = null;
  #|     const cleanupDial = (failed) => {
  #|       ws.removeEventListener("open", onOpen);
  #|       ws.removeEventListener("error", onDialError);
  #|       ws.removeEventListener("close", onDialClose);
  #|       if (failed) {
  #|         removeConnListeners();
  #|       }
  #|       if (timer !== null) {
  #|         clearTimeout(timer);
  #|         timer = null;
  #|       }
  #|       if (parentSignal && onParentAbort) {
  #|         parentSignal.removeEventListener("abort", onParentAbort);
  #|         onParentAbort = null;
  #|       }
  #|     };
  #|     const finish = (outcome) => {
  #|       if (settled) return;
  #|       settled = true;
  #|       cleanupDial(outcome.errKind !== -1);
  #|       resolve(outcome);
  #|     };
  #|     const abortSocket = () => {
  #|       try { ws.close(); } catch (_) {}
  #|     };
  #|     const onOpen = () => {
  #|       finish(ok(state));
  #|     };
  #|     const onDialError = (ev) => {
  #|       const msg = (ev && ev.message) ? String(ev.message)
  #|         : (ev && ev.error && ev.error.message) ? String(ev.error.message)
  #|         : "WebSocket connection failed";
  #|       finish(fail(0, msg));
  #|     };
  #|     const onDialClose = (ev) => {
  #|       const code = (ev && typeof ev.code === "number") ? (ev.code | 0) : 1006;
  #|       const reason = (ev && typeof ev.reason === "string" && ev.reason !== "")
  #|         ? `: ${ev.reason}` : "";
  #|       finish(fail(0, `WebSocket closed before open (code ${code}${reason})`));
  #|     };
  #|     if (ws.readyState === 1) {
  #|       finish(ok(state));
  #|       return;
  #|     }
  #|     if (ws.readyState === 2 || ws.readyState === 3) {
  #|       finish(fail(0, "WebSocket closed before open"));
  #|       return;
  #|     }
  #|     ws.addEventListener("open", onOpen);
  #|     ws.addEventListener("error", onDialError);
  #|     ws.addEventListener("close", onDialClose);
  #|     if (parentSignal) {
  #|       onParentAbort = () => {
  #|         abortSocket();
  #|         finish(fail(4, "WebSocket dial cancelled"));
  #|       };
  #|       parentSignal.addEventListener("abort", onParentAbort, { once: true });
  #|     }
  #|     if (timeoutMs > 0) {
  #|       timer = setTimeout(() => {
  #|         abortSocket();
  #|         finish(fail(0, "WebSocket connect timed out"));
  #|       }, timeoutMs);
  #|     }
  #|   });
  #| }

///|
extern "js" fn js_ws_send_text(
  handle : JsWsHandle,
  text : String,
) -> JsWsOpOutcome =
  #| (state, text) => {
  #|   if (state.localClosed) {
  #|     return { kind: 2, code: 0, msg: "WebSocket connection already closed" };
  #|   }
  #|   if (state.closed) {
  #|     return { kind: 1, code: state.closeCode, msg: state.closeReason };
  #|   }
  #|   if (state.ws.readyState !== 1) {
  #|     return { kind: 2, code: 0, msg: "WebSocket connection is not open" };
  #|   }
  #|   try {
  #|     state.ws.send(text);
  #|     return { kind: 0, code: 0, msg: "" };
  #|   } catch (e) {
  #|     return { kind: 2, code: 0, msg: e && e.message ? String(e.message) : String(e) };
  #|   }
  #| }

///|
extern "js" fn js_ws_send_binary(
  handle : JsWsHandle,
  data : Bytes,
) -> JsWsOpOutcome =
  #| (state, data) => {
  #|   if (state.localClosed) {
  #|     return { kind: 2, code: 0, msg: "WebSocket connection already closed" };
  #|   }
  #|   if (state.closed) {
  #|     return { kind: 1, code: state.closeCode, msg: state.closeReason };
  #|   }
  #|   if (state.ws.readyState !== 1) {
  #|     return { kind: 2, code: 0, msg: "WebSocket connection is not open" };
  #|   }
  #|   try {
  #|     state.ws.send(data);
  #|     return { kind: 0, code: 0, msg: "" };
  #|   } catch (e) {
  #|     return { kind: 2, code: 0, msg: e && e.message ? String(e.message) : String(e) };
  #|   }
  #| }

///|
extern "js" fn js_ws_recv_promise(
  handle : JsWsHandle,
  parent_signal : @js_async.AbortSignal,
) -> @js_async.Promise[JsWsRecvOutcome] =
  #| (state, parentSignal) => {
  #|   const emptyBytes = new Uint8Array(0);
  #|   if (state.queueLen() > 0) {
  #|     return Promise.resolve(state.dequeueFrame());
  #|   }
  #|   if (state.localClosed && state.pendingBlobs === 0) {
  #|     state.closeReported = true;
  #|     return Promise.resolve({ kind: 2, text: "", bytes: emptyBytes, code: 1000, reason: "" });
  #|   }
  #|   if (state.closed && state.pendingBlobs === 0) {
  #|     return Promise.resolve(state.makeCloseOutcome());
  #|   }
  #|   if (parentSignal && parentSignal.aborted) {
  #|     return Promise.resolve({ kind: 4, text: "", bytes: emptyBytes, code: 0, reason: "" });
  #|   }
  #|   return new Promise((resolve) => {
  #|     let onAbort = null;
  #|     const waiter = {
  #|       resolve,
  #|       cleanup: () => {
  #|         if (parentSignal && onAbort) {
  #|           parentSignal.removeEventListener("abort", onAbort);
  #|           onAbort = null;
  #|         }
  #|       },
  #|     };
  #|     if (parentSignal) {
  #|       onAbort = () => {
  #|         const idx = state.waiters.indexOf(waiter);
  #|         if (idx >= 0) {
  #|           state.waiters.splice(idx, 1);
  #|         }
  #|         waiter.cleanup();
  #|         resolve({ kind: 4, text: "", bytes: emptyBytes, code: 0, reason: "" });
  #|       };
  #|       parentSignal.addEventListener("abort", onAbort, { once: true });
  #|     }
  #|     state.waiters.push(waiter);
  #|   });
  #| }

///|
extern "js" fn js_ws_close(
  handle : JsWsHandle,
  code : Int32,
  reason : String,
) -> JsWsOpOutcome =
  #| (state, code, reason) => {
  #|   if (state.localClosed) {
  #|     return { kind: 0, code: 0, msg: "" };
  #|   }
  #|   state.localClosed = true;
  #|   const emptyBytes = new Uint8Array(0);
  #|   if (state.queueLen() === 0 && state.pendingBlobs === 0) {
  #|     while (state.waiters.length > 0) {
  #|       const w = state.waiters.shift();
  #|       w.cleanup();
  #|       w.resolve({ kind: 2, text: "", bytes: emptyBytes, code: 1000, reason: "" });
  #|     }
  #|   }
  #|   if (state.closed || state.ws.readyState === 2 || state.ws.readyState === 3) {
  #|     return { kind: 0, code: 0, msg: "" };
  #|   }
  #|   try {
  #|     state.ws.close(code, reason);
  #|     return { kind: 0, code: 0, msg: "" };
  #|   } catch (e) {
  #|     return { kind: 2, code: 0, msg: e && e.message ? String(e.message) : String(e) };
  #|   }
  #| }

///|
/// Validate WebSocket URL per RFC 6455 §3 (`ws://` or `wss://`, valid
/// authority, and no `#fragment`).
fn validate_ws_url(url : String) -> String raise @ws.WsError {
  match @runtime.split_absolute_url(url) {
    Some((scheme, authority, path_with_query, has_fragment)) => {
      if scheme != "ws" && scheme != "wss" {
        raise @ws.WsError::ConnectFailed(
          "unsupported WebSocket scheme '\{scheme}' (expected ws or wss)",
        )
      }
      if has_fragment {
        raise @ws.WsError::ConnectFailed(
          "WebSocket URL must not contain a '#fragment': \{url}",
        )
      }
      "\{scheme}://\{authority}\{path_with_query}"
    }
    None => raise @ws.WsError::ConnectFailed("invalid WebSocket URL: \{url}")
  }
}

///|
fn is_reserved_ws_header(lower : String) -> Bool {
  lower == "host" ||
  lower == "connection" ||
  lower == "upgrade" ||
  lower == "sec-websocket-key" ||
  lower == "sec-websocket-version" ||
  lower == "sec-websocket-accept" ||
  lower == "sec-websocket-protocol"
}

///|
fn validate_protocols(
  protocols : Array[String],
) -> FixedArray[String] raise @ws.WsError {
  let seen : Map[String, Unit] = Map([])
  let out = FixedArray::make(protocols.length(), "")
  for i in 0..<protocols.length() {
    let proto = protocols[i]
    if !@runtime.is_valid_http_token(proto) {
      raise @ws.WsError::ConnectFailed(
        "invalid WebSocket subprotocol token: '\{proto}'",
      )
    }
    if seen.contains(proto) {
      raise @ws.WsError::ConnectFailed(
        "duplicate WebSocket subprotocol: '\{proto}'",
      )
    }
    seen[proto] = ()
    out[i] = proto
  }
  out
}

///|
/// Merge `defaults` and `headers`, validate RFC 9110 names/values, ignore
/// RFC 6455 reserved handshake headers, and coalesce repeated names (RFC 6265
/// `"; "` for `Cookie`, `", "` for others).
fn prepare_headers(
  defaults : @runtime.Headers,
  headers : @runtime.Headers,
  mode : JsWsHeaderMode,
) -> (FixedArray[String], FixedArray[String]) raise @ws.WsError {
  let order : Array[String] = []
  let canonical : Map[String, String] = Map([])
  let values : Map[String, String] = Map([])
  let add_entry = (name : String, value : String) => {
    if !@runtime.is_valid_http_token(name) {
      raise @ws.WsError::ConnectFailed("invalid WebSocket header name: \{name}")
    }
    if !@runtime.is_valid_header_value(value) {
      raise @ws.WsError::ConnectFailed(
        "invalid WebSocket header value for '\{name}'",
      )
    }
    let lower = name.to_lower()
    if is_reserved_ws_header(lower) {
      return
    }
    match values.get(lower) {
      None => {
        order.push(lower)
        canonical[lower] = if lower == "cookie" { "Cookie" } else { name }
        values[lower] = value
      }
      Some(existing) => {
        let sep = if lower == "cookie" { "; " } else { ", " }
        values[lower] = existing + sep + value
      }
    }
  }
  for pair in defaults.entries() {
    if !headers.contains(pair.0) {
      add_entry(pair.0, pair.1)
    }
  }
  for pair in headers.entries() {
    add_entry(pair.0, pair.1)
  }
  match mode {
    JsWsHeaderMode::Ignore => (FixedArray::make(0, ""), FixedArray::make(0, ""))
    JsWsHeaderMode::Reject =>
      if !order.is_empty() {
        raise @ws.WsError::ConnectFailed(
          "JsWsDialer (header_mode=Reject) cannot send custom HTTP headers over browser WebSocket",
        )
      } else {
        (FixedArray::make(0, ""), FixedArray::make(0, ""))
      }
    JsWsHeaderMode::NodeOptions => {
      let len = order.length()
      let h_names = FixedArray::make(len, "")
      let h_values = FixedArray::make(len, "")
      for i in 0..<len {
        let lower = order[i]
        h_names[i] = canonical.get(lower).unwrap_or(lower)
        h_values[i] = values.get(lower).unwrap_or("")
      }
      (h_names, h_values)
    }
  }
}

///|
/// WHATWG `WebSocket.close` only permits status code `1000` or `3000..=4999`.
fn is_valid_whatwg_close_code(code : UInt16) -> Bool {
  code == 1000 || (code >= 3000 && code <= 4999)
}

///|
/// Dial a WebSocket and return the concrete `JsWsConn` handle (exposing
/// `protocol()` and `url()` in addition to the `@ws.WsConn` methods).
pub async fn JsWsDialer::dial_js(
  self : JsWsDialer,
  url~ : String,
  headers~ : @runtime.Headers = @runtime.Headers::new(),
  protocols~ : Array[String] = [],
) -> JsWsConn raise @ws.WsError {
  let normalized = validate_ws_url(url)
  let proto_arr = validate_protocols(protocols)
  let (h_names, h_values) = prepare_headers(
    self.default_headers,
    headers,
    self.header_mode,
  )
  let timeout_ms = match self.connect_timeout_ms {
    Some(ms) if ms <= 0 =>
      raise @ws.WsError::ConnectFailed("WebSocket connect timed out")
    Some(ms) => ms
    None => 0
  }
  let use_node_options = self.header_mode is JsWsHeaderMode::NodeOptions
  let outcome = @js_async.run_promise(signal => {
    js_ws_dial_promise(
      normalized, proto_arr, h_names, h_values, use_node_options, timeout_ms, signal,
    )
  }) catch {
    _ => raise @ws.WsError::Cancelled
  }
  match outcome.error_kind() {
    -1 => { handle: outcome.handle(), }
    4 => raise @ws.WsError::Cancelled
    _ => raise @ws.WsError::ConnectFailed(outcome.error_message())
  }
}

///|
pub impl @ws.WebSocketDialer for JsWsDialer with fn dial(
  self,
  url~,
  headers~,
  protocols~,
) {
  self.dial_js(url~, headers~, protocols~) as &@ws.WsConn
}

///|
pub extend JsWsDialer with @ws.WebSocketDialer::{dial}

///|
pub impl @ws.WsConn for JsWsConn with fn send(self, msg) {
  let outcome = match msg {
    @ws.WsMessage::Text(text) => js_ws_send_text(self.handle, text)
    @ws.WsMessage::Binary(bytes) => js_ws_send_binary(self.handle, bytes)
  }
  match outcome.kind() {
    0 => ()
    1 =>
      raise @ws.WsError::Closed(
        code=outcome.code().to_uint16(),
        reason=outcome.message(),
      )
    _ => raise @ws.WsError::Io(outcome.message())
  }
}

///|
pub impl @ws.WsConn for JsWsConn with fn recv(self) {
  let outcome = @js_async.run_promise(signal => {
    js_ws_recv_promise(self.handle, signal)
  }) catch {
    _ => raise @ws.WsError::Cancelled
  }
  match outcome.kind() {
    0 => Some(@ws.WsMessage::Text(outcome.text()))
    1 => Some(@ws.WsMessage::Binary(outcome.bytes()))
    2 => None
    3 =>
      raise @ws.WsError::Closed(
        code=outcome.code().to_uint16(),
        reason=outcome.reason(),
      )
    4 => raise @ws.WsError::Cancelled
    _ => raise @ws.WsError::Io(outcome.reason())
  }
}

///|
pub impl @ws.WsConn for JsWsConn with fn close(self, code~, reason~) {
  if !is_valid_whatwg_close_code(code) {
    raise @ws.WsError::Protocol(
      "invalid WHATWG WebSocket close code \{code} (must be 1000 or 3000..=4999)",
    )
  }
  if @runtime.utf8_encode(reason).length() > 123 {
    raise @ws.WsError::Protocol(
      "WebSocket close reason exceeds 123 UTF-8 bytes",
    )
  }
  let outcome = js_ws_close(self.handle, code.to_int(), reason)
  match outcome.kind() {
    0 => ()
    _ => raise @ws.WsError::Io(outcome.message())
  }
}

///|
pub extend JsWsConn with @ws.WsConn::{send, recv, close}
