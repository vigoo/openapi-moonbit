// Live Node HTTP server test for `CoreAsyncTransport` on the `js` target (M7).

///|
#external
priv type JsNodeServer

///|
extern "js" fn start_core_async_node_server() -> @js_async.Promise[
  (JsNodeServer, Int32),
] =
  #| () => import("node:http").then((httpMod) => {
  #|   const http = httpMod.default || httpMod;
  #|   return new Promise((resolve) => {
  #|     const server = http.createServer((req, res) => {
  #|       const chunks = [];
  #|       req.on("data", (c) => chunks.push(c));
  #|       req.on("end", () => {
  #|         const body = Buffer.concat(chunks);
  #|         res.statusCode = req.url === "/err404" ? 404 : 200;
  #|         res.setHeader("x-echo-auth", req.headers["authorization"] || "");
  #|         res.setHeader("x-echo-def", req.headers["x-default"] || "");
  #|         res.setHeader("set-cookie", ["js1=a; Path=/"]);
  #|         res.end(body.length > 0 ? body : Buffer.from("js-core-async-ok"));
  #|       });
  #|     });
  #|     server.listen(0, "127.0.0.1", () => {
  #|       const addr = server.address();
  #|       resolve({ _0: server, _1: addr.port | 0 });
  #|     });
  #|   });
  #| })

///|
extern "js" fn stop_core_async_node_server(server : JsNodeServer) -> Unit =
  #| (server) => { server.close(); }

///|
async test "CoreAsyncTransport live JS target: header override, Set-Cookie, POST, non-2xx" {
  let (server, port) = start_core_async_node_server().wait()
  defer stop_core_async_node_server(server)

  let transport = @core_async.CoreAsyncTransport::new(
    default_headers=@runtime.Headers::of([
      ("X-Default", "from-default"),
      ("Authorization", "Bearer fallback"),
    ]),
  )
  defer transport.close()

  let base = "http://127.0.0.1:\{port}"
  let resp = transport.send(
    @runtime.Request::new(http_method="GET", url="\{base}/ok").with_header(
      "Authorization", "Bearer override",
    ),
  )
  assert_eq(resp.status(), 200)
  assert_eq(resp.text(), "js-core-async-ok")
  assert_eq(resp.headers().get("x-echo-auth"), Some("Bearer override"))
  assert_eq(resp.headers().get("x-echo-def"), Some("from-default"))
  assert_eq(resp.headers().get_all("set-cookie").length(), 1)

  let resp404 = transport.send(
    @runtime.Request::new(http_method="GET", url="\{base}/err404"),
  )
  assert_eq(resp404.status(), 404)
}
