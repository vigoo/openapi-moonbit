// WHATWG HTML Standard §9.2.6 Server-Sent Events (`text/event-stream`) parser
// layered over `&ByteStream` (plan 7.7).

///|
/// A single dispatched Server-Sent Event.
#derive(Debug, Eq)
pub(all) struct SseEvent {
  /// Event type (`"message"` by default when no `event:` field was sent).
  event : String
  /// Payload constructed by joining `data:` lines with `"\n"`.
  data : String
  /// Last event ID (persisted across subsequent events per WHATWG §9.2.6).
  id : String?
  /// Reconnection delay in milliseconds if the server sent a valid `retry:`.
  retry_ms : Int32?
}

///|
/// Streaming WHATWG Server-Sent Events reader over `&ByteStream`.
pub struct SseStream {
  priv reader : LineReader
  priv max_event_bytes : Int32
  priv mut last_event_id : String?
  priv mut retry_ms : Int32?
}

///|
/// Create an `SseStream` over `body` with configurable per-line and per-event byte limits.
pub fn SseStream::new(
  body : &ByteStream,
  max_line_bytes~ : Int32 = DEFAULT_MAX_LINE_BYTES,
  max_event_bytes~ : Int32 = 4194304,
) -> SseStream {
  {
    reader: LineReader::new(body, allow_bare_cr=true, max_line_bytes~),
    max_event_bytes,
    last_event_id: None,
    retry_ms: None,
  }
}

///|
/// Most recent event ID received from the stream (persisted across events per WHATWG §9.2.6).
pub fn SseStream::last_event_id(self : SseStream) -> String? {
  self.last_event_id
}

///|
/// Most recent reconnection delay (`retry:` field) in milliseconds, if sent by the server.
pub fn SseStream::retry_ms(self : SseStream) -> Int32? {
  self.retry_ms
}

///|
/// Close the underlying byte stream and stop yielding buffered events. Idempotent.
pub fn SseStream::close(self : SseStream) -> Unit {
  self.reader.close()
}

///|
fn parse_ascii_digits_i32(s : String) -> Int32? {
  if s.is_empty() {
    return None
  }
  let mut acc : Int32 = 0
  for ch in s {
    if !(ch is ('0'..<='9')) {
      return None
    }
    let d = ch.to_int() - '0'.to_int()
    if acc > (2147483647 - d) / 10 {
      return None
    }
    acc = acc * 10 + d
  }
  Some(acc)
}

///|
async fn SseStream::read_line(
  self : SseStream,
) -> String? raise @runtime.TransportError {
  match self.reader.read_line_bytes() {
    Some(bytes) => Some(@runtime.utf8_decode(bytes))
    None => None
  }
}

///|
/// Read the next complete `SseEvent`, or `None` when the stream ends.
/// Per WHATWG HTML Standard §9.2.6, events are only dispatched on a blank line;
/// any incomplete event buffered at EOF is discarded.
pub async fn SseStream::next(
  self : SseStream,
) -> SseEvent? raise @runtime.TransportError {
  let mut event_type = ""
  let data_lines : Array[String] = []
  let mut data_bytes : Int64 = 0L
  let mut has_data = false
  let mut pending_id : String? = None
  let mut has_pending_id = false
  while true {
    match self.read_line() {
      None =>
        // WHATWG §9.2.6: discard incomplete event at EOF without dispatching.
        return None
      Some("") => {
        if has_pending_id {
          self.last_event_id = pending_id
          has_pending_id = false
        }
        if has_data {
          let ev_name = if event_type == "" { "message" } else { event_type }
          return Some({
            event: ev_name,
            data: data_lines.join("\n"),
            id: self.last_event_id,
            retry_ms: self.retry_ms,
          })
        } else {
          // Empty block resets pending event type per WHATWG §9.2.6.
          event_type = ""
        }
      }
      Some(line) => {
        if line.has_prefix(":") {
          continue
        }
        let (field, value) = match line.find(":") {
          Some(colon) => {
            let f = line[:colon].to_owned()
            let rest = line[colon + 1:].to_owned()
            let v = if rest.has_prefix(" ") {
              rest[1:].to_owned()
            } else {
              rest
            }
            (f, v)
          }
          None => (line, "")
        }
        match field {
          "event" => event_type = value
          "data" => {
            has_data = true
            let sep_bytes : Int64 = if data_lines.is_empty() { 0L } else { 1L }
            let val_bytes = @runtime.utf8_encode(value).length().to_int64()
            data_bytes = data_bytes + sep_bytes + val_bytes
            if self.max_event_bytes > 0 &&
              data_bytes > self.max_event_bytes.to_int64() {
              self.close()
              raise @runtime.TransportError::Protocol(
                "SSE event payload exceeded max_event_bytes (\{self.max_event_bytes})",
              )
            }
            data_lines.push(value)
          }
          "id" =>
            // WHATWG §9.2.6: ignore id field containing U+0000 NULL
            if !value.contains("\u{0000}") {
              pending_id = Some(value)
              has_pending_id = true
            }
          "retry" =>
            match parse_ascii_digits_i32(value) {
              Some(ms) => self.retry_ms = Some(ms)
              None => ()
            }
          _ => ()
        }
      }
    }
  }
  None
}
