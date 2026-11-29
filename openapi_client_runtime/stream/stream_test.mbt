// Unit tests for `vigoo/openapi_client_runtime/stream`: SSE (WHATWG §9.2.6),
// NDJSON / JSON Lines, and chunked BinaryStream across arbitrary byte splits.

///|
async test "SseStream handles BOM, CRLF/CR/LF, mid-UTF8 splits, multi-line data, comments, id, retry" {
  let payload = "\u{feff}:keepalive\r\n" +
    "id: 42\r\n" +
    "retry: 1500\r\n" +
    "event: update\r\n" +
    "data: hello\r\n" +
    "data: world 🌍\r\n" +
    "\r\n" +
    "id: bad\u{0000}id\n" +
    "data:second\r" +
    "\r" +
    "id: truncated\n" +
    "data: never-dispatched-at-eof"
  let raw = @runtime.utf8_encode(payload)
  // Split into tiny 2-byte chunks to torture UTF-8 & CRLF boundary handling!
  let chunks : Array[Bytes] = []
  let mut i : Int32 = 0
  while i < raw.length() {
    let end = if i + 2 < raw.length() { i + 2 } else { raw.length() }
    chunks.push(raw[i:end].to_owned())
    i = end
  }
  let sse = @stream.SseStream::new(
    @stream.ChunkedByteStream::from_chunks(chunks) as &@stream.ByteStream,
  )
  let ev1 = sse.next().unwrap()
  assert_eq(ev1.event, "update")
  assert_eq(ev1.data, "hello\nworld 🌍")
  assert_eq(ev1.id, Some("42"))
  assert_eq(ev1.retry_ms, Some(1500))
  // Second event inherits id "42" because U+0000 id was ignored per WHATWG spec!
  let ev2 = sse.next().unwrap()
  assert_eq(ev2.event, "message")
  assert_eq(ev2.data, "second")
  assert_eq(ev2.id, Some("42"))
  assert_eq(ev2.retry_ms, Some(1500))
  assert_eq(sse.next(), None)
  // Incomplete trailing event must NOT have mutated last_event_id!
  assert_eq(sse.last_event_id(), Some("42"))
  sse.close()
}

///|
async test "NdjsonStream decodes chunked JSON lines with BOM and surfaces decode errors" {
  let chunks = [
    @runtime.utf8_encode("\u{feff}{\"a\":1}\n\n{\"a\":"),
    @runtime.utf8_encode("2}\r\n{\"a\":3}"),
  ]
  let nd : @stream.NdjsonStream[@cjson.Json] = @stream.NdjsonStream::new(
    @stream.ChunkedByteStream::from_chunks(chunks) as &@stream.ByteStream,
  )
  assert_eq(nd.next().unwrap().stringify(), "{\"a\":1}")
  assert_eq(nd.next().unwrap().stringify(), "{\"a\":2}")
  assert_eq(nd.next().unwrap().stringify(), "{\"a\":3}")
  assert_eq(nd.next(), None)

  let bad_nd : @stream.NdjsonStream[@cjson.Json] = @stream.NdjsonStream::new(
    @stream.ChunkedByteStream::from_bytes(@runtime.utf8_encode("{not json}\n"))
    as &@stream.ByteStream,
  )
  let res : Result[@cjson.Json?, @stream.StreamDecodeError] = Ok(bad_nd.next()) catch {
    e => Err(e)
  }
  guard res is Err(@stream.StreamDecodeError::Decode(line="{not json}", ..)) else {
    fail("expected Decode error, got \{@debug.to_string(res)}")
  }
}

///|
async test "BinaryStream reads incremental chunks and read_all drains cleanly" {
  let s1 = @stream.BinaryStream::new(
    @stream.ChunkedByteStream::from_chunks([b"\x01\x02", b"", b"\x03\x04"])
    as &@stream.ByteStream,
  )
  assert_eq(s1.next(), Some(b"\x01\x02"))
  assert_eq(s1.next(), Some(b"\x03\x04"))
  assert_eq(s1.next(), None)

  let s2 = @stream.BinaryStream::new(
    @stream.ChunkedByteStream::from_chunks([b"ab", b"cd"])
    as &@stream.ByteStream,
  )
  assert_eq(s2.read_all(), b"abcd")
}
