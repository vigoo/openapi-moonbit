// Scripted `MockTransport` implementing `@runtime.Transport` (plan 4.4).
// Records every received request (snapshotting headers) and returns either
// queued canned responses/errors or the result of a custom handler closure.

///|
priv enum ScriptedOutcome {
  Respond(@runtime.Response)
  Stream(status~ : Int32, headers~ : @runtime.Headers, chunks~ : Array[Bytes])
  Fail(@runtime.TransportError)
}

///|
/// In-memory scripted transport for generated client and unit tests.
pub struct MockTransport {
  priv recorded : Array[@runtime.Request]
  priv queue : Array[ScriptedOutcome]
  priv mut cursor : Int32
  priv handler : ((@runtime.Request) -> @runtime.Response raise @runtime.TransportError)?
}

///|
/// Create a queue-driven mock transport. Push canned responses with
/// `push_response`, `push_json`, or `push_error`.
pub fn MockTransport::new() -> MockTransport {
  { recorded: [], queue: [], cursor: 0, handler: None, }
}

///|
/// Create a handler-driven mock transport.
pub fn MockTransport::with_handler(
  handler : (@runtime.Request) -> @runtime.Response raise @runtime.TransportError,
) -> MockTransport {
  { recorded: [], queue: [], cursor: 0, handler: Some(handler), }
}

///|
pub fn MockTransport::push_response(
  self : MockTransport,
  response : @runtime.Response,
) -> MockTransport {
  self.queue.push(Respond(response))
  self
}

///|
/// Queue a JSON response with `Content-Type: application/json`.
pub fn MockTransport::push_json(
  self : MockTransport,
  status~ : Int32 = 200,
  json~ : @cjson.Json,
  headers~ : Array[(String, String)] = [],
) -> MockTransport {
  let hdrs = @runtime.Headers::of(headers)
  if !hdrs.contains("Content-Type") {
    hdrs.set("Content-Type", "application/json")
  }
  self.queue.push(
    Respond(
      @runtime.Response::new(
        status~,
        headers=hdrs,
        body=@runtime.utf8_encode(json.stringify()),
      ),
    ),
  )
  self
}

///|
/// Queue a chunked streaming response (for `@stream.StreamingTransport::send_stream`
/// or coalesced into a single body if consumed via `@runtime.Transport::send`).
pub fn MockTransport::push_stream(
  self : MockTransport,
  status~ : Int32 = 200,
  headers~ : Array[(String, String)] = [],
  chunks~ : Array[Bytes],
) -> MockTransport {
  self.queue.push(
    Stream(status~, headers=@runtime.Headers::of(headers), chunks=chunks.copy()),
  )
  self
}

///|
/// Queue a transport error.
pub fn MockTransport::push_error(
  self : MockTransport,
  err : @runtime.TransportError,
) -> MockTransport {
  self.queue.push(Fail(err))
  self
}

///|
/// All recorded requests in chronological order (cloned to prevent mutating
/// recorded history).
pub fn MockTransport::requests(self : MockTransport) -> Array[@runtime.Request] {
  self.recorded.map(r => r.clone())
}

///|
/// Most recently recorded request, if any (cloned).
pub fn MockTransport::last_request(self : MockTransport) -> @runtime.Request? {
  if self.recorded.is_empty() {
    None
  } else {
    Some(self.recorded[self.recorded.length() - 1].clone())
  }
}

///|
pub fn MockTransport::request_count(self : MockTransport) -> Int32 {
  self.recorded.length()
}

///|
/// Number of queued scripted outcomes not yet consumed (`0` in handler mode).
pub fn MockTransport::remaining(self : MockTransport) -> Int32 {
  if self.handler is Some(_) {
    0
  } else {
    self.queue.length() - self.cursor
  }
}

///|
/// Clear recorded requests and queued outcomes.
pub fn MockTransport::clear(self : MockTransport) -> Unit {
  self.recorded.clear()
  self.queue.clear()
  self.cursor = 0
}

///|
fn snapshot_request(req : @runtime.Request) -> @runtime.Request {
  req.clone()
}

///|
pub impl @runtime.Transport for MockTransport with fn send(self, req) {
  self.recorded.push(snapshot_request(req))
  match self.handler {
    Some(f) => f(req)
    None => {
      if self.cursor >= self.queue.length() {
        raise @runtime.TransportError::Protocol(
          "MockTransport: no scripted response queued for \{req.http_method()} \{req.url()}",
        )
      }
      let next = self.queue[self.cursor]
      self.cursor += 1
      match next {
        Respond(resp) => resp
        Stream(status~, headers~, chunks~) => {
          let buf = Buffer()
          for c in chunks {
            buf.write_bytesview(c[:])
          }
          @runtime.Response::new(status~, headers~, body=buf.to_bytes())
        }
        Fail(err) => raise err
      }
    }
  }
}

///|
pub extend MockTransport with @runtime.Transport::{send}

///|
pub impl @stream.StreamingTransport for MockTransport with fn send_stream(
  self,
  req,
) {
  self.recorded.push(snapshot_request(req))
  match self.handler {
    Some(f) => {
      let resp = f(req)
      let body = @stream.ChunkedByteStream::from_bytes(resp.body())
        as &@stream.ByteStream
      @stream.StreamingResponse::new(
        status=resp.status(),
        headers=resp.headers(),
        body~,
      )
    }
    None => {
      if self.cursor >= self.queue.length() {
        raise @runtime.TransportError::Protocol(
          "MockTransport: no scripted response queued for \{req.http_method()} \{req.url()}",
        )
      }
      let next = self.queue[self.cursor]
      self.cursor += 1
      match next {
        Respond(resp) => {
          let body = @stream.ChunkedByteStream::from_bytes(resp.body())
            as &@stream.ByteStream
          @stream.StreamingResponse::new(
            status=resp.status(),
            headers=resp.headers(),
            body~,
          )
        }
        Stream(status~, headers~, chunks~) => {
          let body = @stream.ChunkedByteStream::from_chunks(chunks)
            as &@stream.ByteStream
          @stream.StreamingResponse::new(status~, headers~, body~)
        }
        Fail(err) => raise err
      }
    }
  }
}

///|
pub extend MockTransport with @stream.StreamingTransport::{send_stream}
