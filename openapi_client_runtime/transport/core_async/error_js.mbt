// Error classification for the `js` target.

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
    _ =>
      if @async.is_being_cancelled() {
        @runtime.TransportError::Cancelled
      } else {
        @runtime.TransportError::Network(err.to_string())
      }
  }
}
