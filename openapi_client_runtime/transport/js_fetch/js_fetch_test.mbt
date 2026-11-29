// JavaScript tests for `JsFetchTransport`: both deterministic mocked
// `globalThis.fetch` tests and a live Node `http` server round-trip test.

///|
#external
priv type SavedFetch

///|
extern "js" fn install_mock_fetch() -> SavedFetch =
  #| () => {
  #|   const prev = globalThis.fetch;
  #|   globalThis.fetch = (url, init) => {
  #|     const s = String(url);
  #|     if (s.startsWith("http://127.0.0.1:")) {
  #|       return prev(url, init);
  #|     }
  #|     if (s.includes("/network-fail")) {
  #|       return Promise.reject(new TypeError("failed to fetch"));
  #|     }
  #|     if (s.includes("/abort-fail")) {
  #|       const e = new Error("aborted by caller");
  #|       e.name = "AbortError";
  #|       return Promise.reject(e);
  #|     }
  #|     if (s.includes("/slow")) {
  #|       return new Promise((_resolve, reject) => {
  #|         if (init && init.signal) {
  #|           init.signal.addEventListener("abort", () => {
  #|             const e = new Error("aborted");
  #|             e.name = "AbortError";
  #|             reject(e);
  #|           });
  #|         }
  #|       });
  #|     }
  #|     if (s.includes("/status404")) {
  #|       return Promise.resolve(new Response("not here", { status: 404 }));
  #|     }
  #|     const respHeaders = new Headers({
  #|       "x-seen-method": init.method,
  #|       "x-seen-auth": init.headers.get("authorization") || "",
  #|       "x-seen-default": init.headers.get("x-default") || "",
  #|       "x-seen-cookie": init.headers.get("cookie") || "",
  #|       "x-seen-credentials": init.credentials || "",
  #|       "x-seen-redirect": init.redirect || "",
  #|       "x-seen-has-body": init.body ? "yes" : "no",
  #|     });
  #|     respHeaders.append("set-cookie", "a=1; Path=/");
  #|     respHeaders.append("set-cookie", "b=2; Secure");
  #|     const outBody = init.body ? init.body : new Uint8Array([0x4f, 0x4b]);
  #|     return Promise.resolve(new Response(outBody, { status: 201, headers: respHeaders }));
  #|   };
  #|   return prev;
  #| }

///|
extern "js" fn restore_fetch(prev : SavedFetch) -> Unit =
  #| (prev) => { globalThis.fetch = prev; }

///|
#external
priv type LiveNodeServer

///|
extern "js" fn start_node_echo_server_promise() -> @js_async.Promise[
  (LiveNodeServer, Int32),
] =
  #| () => import("node:http").then((httpMod) => {
  #|   const http = httpMod.default || httpMod;
  #|   return new Promise((resolve) => {
  #|     const server = http.createServer((req, res) => {
  #|       const chunks = [];
  #|       req.on("data", (c) => chunks.push(c));
  #|       req.on("end", () => {
  #|         const body = Buffer.concat(chunks);
  #|         res.statusCode = req.url === "/err500" ? 500 : 200;
  #|         res.setHeader("x-echo-method", req.method || "");
  #|         res.setHeader("x-echo-custom", req.headers["x-custom"] || "");
  #|         res.setHeader("set-cookie", ["c1=v1; Path=/", "c2=v2; HttpOnly"]);
  #|         res.end(body.length > 0 ? body : Buffer.from('{"live":true}'));
  #|       });
  #|     });
  #|     server.listen(0, "127.0.0.1", () => {
  #|       const addr = server.address();
  #|       resolve({ _0: server, _1: addr.port | 0 });
  #|     });
  #|   });
  #| })

///|
extern "js" fn stop_node_server(server : LiveNodeServer) -> Unit =
  #| (server) => { server.close(); }

///|
async test "JsFetchTransport validates URLs, HTTP methods, options, headers, GET body, and timeout<=0" {
  let transport = @js_fetch.JsFetchTransport::new()
  for
    bad_url in [
      "", "ftp://example.com/a", "http://", "http://example.com/a b", "//protocol-rel",
      "/\\evil.com", "http://[]:8080/x", "http://example.com:99999/x",
    ] {
    let res : Result[@runtime.Response, @runtime.TransportError] = Ok(
      transport.send(@runtime.Request::new(http_method="GET", url=bad_url)),
    ) catch {
      e => Err(e)
    }
    guard res is Err(@runtime.TransportError::InvalidUrl(_)) else {
      fail("expected InvalidUrl for '\{bad_url}', got \{@debug.to_string(res)}")
    }
  }
  let bad_meth : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(@runtime.Request::new(http_method="BAD METHOD", url="/ok")),
  ) catch {
    e => Err(e)
  }
  guard bad_meth is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error, got \{@debug.to_string(bad_meth)}")
  }
  let bad_cred = @js_fetch.JsFetchTransport::new(credentials="bogus")
  let bc_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    bad_cred.send(@runtime.Request::new(http_method="GET", url="/ok")),
  ) catch {
    e => Err(e)
  }
  guard bc_res is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on bad credentials")
  }
  let bad_hdr_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(
      @runtime.Request::new(http_method="GET", url="/ok").with_header(
        "X-Bad", "v\r\nX-Inj: 1",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard bad_hdr_res is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on CRLF header")
  }
  let get_body_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(
      @runtime.Request::new(http_method="GET", url="/ok").with_body(
        content_type="text/plain",
        body=b"x",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard get_body_res is Err(@runtime.TransportError::Protocol(_)) else {
    fail("expected Protocol error on GET body")
  }
  let zero_to = @js_fetch.JsFetchTransport::new(timeout_ms=0)
  let zt_res : Result[@runtime.Response, @runtime.TransportError] = Ok(
    zero_to.send(@runtime.Request::new(http_method="GET", url="/ok")),
  ) catch {
    e => Err(e)
  }
  assert_eq(zt_res, Err(@runtime.TransportError::Timeout))
}

///|
async test "JsFetchTransport mocked fetch: headers, binary body, relative URL, Set-Cookie, errors, timeout" {
  let prev = install_mock_fetch()
  defer restore_fetch(prev)

  let transport = @js_fetch.JsFetchTransport::new(
    default_headers=@runtime.Headers::of([
      ("X-Default", "def"),
      ("Authorization", "Bearer fallback"),
    ]),
    credentials="include",
    redirect="manual",
  )

  // POST with binary body + header override + repeated Cookie joining + relative URL
  let payload = b"\x00\x01\xFE\xFF"
  let req = @runtime.Request::new(http_method="post", url="/api/items")
    .with_header("Authorization", "Bearer real")
    .with_body(content_type="application/octet-stream", body=payload)
  req.headers().append("Cookie", "a=1")
  req.headers().append("Cookie", "b=2")
  let resp = transport.send(req)
  assert_eq(resp.status(), 201)
  assert_eq(resp.headers().get("x-seen-method"), Some("POST"))
  assert_eq(resp.headers().get("x-seen-auth"), Some("Bearer real"))
  assert_eq(resp.headers().get("x-seen-default"), Some("def"))
  assert_eq(resp.headers().get("x-seen-cookie"), Some("a=1; b=2"))
  assert_eq(resp.headers().get("x-seen-credentials"), Some("include"))
  assert_eq(resp.headers().get("x-seen-redirect"), Some("manual"))
  assert_eq(resp.headers().get("x-seen-has-body"), Some("yes"))
  assert_eq(resp.body(), payload)
  assert_eq(resp.headers().get_all("set-cookie").length(), 2)

  // Custom extension method preserves casing
  let custom_resp = transport.send(
    @runtime.Request::new(http_method="CustomVerb", url="/api/ext"),
  )
  assert_eq(custom_resp.headers().get("x-seen-method"), Some("CustomVerb"))

  // Non-2xx returns normally
  let resp404 = transport.send(
    @runtime.Request::new(
      http_method="GET",
      url="https://example.com/status404",
    ),
  )
  assert_eq(resp404.status(), 404)
  assert_eq(resp404.text(), "not here")

  // Network error -> Network
  let net_err : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(
      @runtime.Request::new(
        http_method="GET",
        url="https://example.com/network-fail",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  guard net_err is Err(@runtime.TransportError::Network(_)) else {
    fail("expected Network error, got \{@debug.to_string(net_err)}")
  }

  // AbortError -> Cancelled
  let abort_err : Result[@runtime.Response, @runtime.TransportError] = Ok(
    transport.send(
      @runtime.Request::new(
        http_method="GET",
        url="https://example.com/abort-fail",
      ),
    ),
  ) catch {
    e => Err(e)
  }
  assert_eq(abort_err, Err(@runtime.TransportError::Cancelled))

  // Timeout -> Timeout
  let timed = @js_fetch.JsFetchTransport::new(timeout_ms=30)
  let timeout_err : Result[@runtime.Response, @runtime.TransportError] = Ok(
    timed.send(
      @runtime.Request::new(http_method="GET", url="https://example.com/slow"),
    ),
  ) catch {
    e => Err(e)
  }
  assert_eq(timeout_err, Err(@runtime.TransportError::Timeout))
}

///|
async test "JsFetchTransport live round-trip against local Node HTTP server" {
  let (server, port) = start_node_echo_server_promise().wait()
  defer stop_node_server(server)

  let transport = @js_fetch.JsFetchTransport::new()
  let base = "http://127.0.0.1:\{port}"

  let get_resp = transport.send(
    @runtime.Request::new(http_method="GET", url="\{base}/live").with_header(
      "X-Custom", "hello-js",
    ),
  )
  assert_eq(get_resp.status(), 200)
  assert_eq(get_resp.headers().get("x-echo-method"), Some("GET"))
  assert_eq(get_resp.headers().get("x-echo-custom"), Some("hello-js"))
  assert_eq(get_resp.text(), "{\"live\":true}")
  assert_eq(get_resp.headers().get_all("set-cookie").length(), 2)

  let post_resp = transport.send(
    @runtime.Request::new(http_method="POST", url="\{base}/echo").with_body(
      content_type="application/octet-stream",
      body=b"\xDE\xAD\xBE\xEF",
    ),
  )
  assert_eq(post_resp.status(), 200)
  assert_eq(post_resp.body(), b"\xDE\xAD\xBE\xEF")

  let err_resp = transport.send(
    @runtime.Request::new(http_method="GET", url="\{base}/err500"),
  )
  assert_eq(err_resp.status(), 500)
}
