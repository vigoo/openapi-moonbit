///|
/// Trait doc.
pub(open) trait Transport {
  async fn send(self : Self, body : Bytes) -> String
  async fn close(self : Self) -> Unit
}

///|
pub impl Transport for HttpTransport with fn send(
  self : HttpTransport,
  body : Bytes,
) -> String raise {
  "sent \{body} bytes"
}

///|
pub impl Transport for HttpTransport with fn close(self : HttpTransport) -> Unit {
  ()
}

///|
pub extend HttpTransport with Transport::{ send, close }
