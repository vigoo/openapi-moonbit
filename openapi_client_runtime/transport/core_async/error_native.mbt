// Error classification for `native` and `wasm` targets, where
// `@http.ProtocolError` and `@http.ProxyError` exist.

///|
fn classify_http_error(err : Error) -> @runtime.TransportError {
  match err {
    @runtime.TransportError::Network(msg) =>
      @runtime.TransportError::Network(msg)
    @runtime.TransportError::InvalidUrl(msg) =>
      @runtime.TransportError::InvalidUrl(msg)
    @runtime.TransportError::Protocol(msg) =>
      @runtime.TransportError::Protocol(msg)
    @runtime.TransportError::Timeout => @runtime.TransportError::Timeout
    @runtime.TransportError::Cancelled => @runtime.TransportError::Cancelled
    @async.TimeoutError => @runtime.TransportError::Timeout
    @http.ProtocolError::BadMessage =>
      @runtime.TransportError::Protocol("HTTP protocol error: BadMessage")
    @http.ProtocolError::HttpVersionNotSupported(v) =>
      @runtime.TransportError::Protocol("HTTP version not supported: \{v}")
    @http.ProtocolError::NotImplemented =>
      @runtime.TransportError::Protocol("HTTP protocol error: NotImplemented")
    @http.ProxyError::ProxyError(hdr) =>
      @runtime.TransportError::Network(
        "HTTP proxy error: \{hdr.code} \{hdr.reason}",
      )
    _ =>
      if @async.is_being_cancelled() {
        @runtime.TransportError::Cancelled
      } else {
        @runtime.TransportError::Network(err.to_string())
      }
  }
}
