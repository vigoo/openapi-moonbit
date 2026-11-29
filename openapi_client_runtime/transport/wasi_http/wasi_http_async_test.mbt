// Async trait dispatch test for `WasiHttpTransport` (native, js, wasm).

///|
priv struct AsyncFakeWasiHandler {
  status : UInt16
}

///|
impl @wasi_http.WasiOutgoingHandler for AsyncFakeWasiHandler with fn handle(
  self,
  _req,
) {
  { status: self.status, headers: [], body: b"wasi-ok", }
}

///|
async fn[T : @runtime.Transport] send_via_trait(
  t : T,
) -> @runtime.Response raise @runtime.TransportError {
  t.send(@runtime.Request::new(http_method="GET", url="https://example.com/ok"))
}

///|
async test "WasiHttpTransport satisfies async @runtime.Transport trait" {
  let transport = @wasi_http.WasiHttpTransport::new({ status: 418, })
  let resp = send_via_trait(transport)
  assert_eq(resp.status(), 418)
  assert_eq(resp.text(), "wasi-ok")
}
