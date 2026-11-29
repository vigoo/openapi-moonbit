// NDJSON / JSON Lines (`application/x-ndjson`, `application/jsonl`) streaming
// decoder layered over `&ByteStream` (plan 7.7).

///|
/// Errors raised while reading and decoding an `NdjsonStream[T]`.
#derive(Debug, Eq)
pub(all) suberror StreamDecodeError {
  /// Underlying HTTP stream or line-limit transport failure.
  Transport(@runtime.TransportError)
  /// Invalid UTF-8, invalid JSON syntax, or schema decode failure on a line.
  Decode(line~ : String, message~ : String)
}

///|
/// Typed streaming NDJSON / JSON Lines reader over `&ByteStream`.
/// Enforces strict UTF-8 (RFC 8259 §8.1), O(N) line scanning, and bounded line
/// buffering.
pub struct NdjsonStream[T] {
  priv reader : LineReader
  priv decode : (@cjson.Json, @cjson.DecodeContext) -> T raise @cjson.JsonDecodeError
}

///|
/// Create an `NdjsonStream[T]` decoding each non-empty line via `T`'s `FromJson` impl.
pub fn[T : @cjson.FromJson] NdjsonStream::new(
  body : &ByteStream,
  max_line_bytes~ : Int32 = DEFAULT_MAX_LINE_BYTES,
) -> NdjsonStream[T] {
  {
    reader: LineReader::new(body, allow_bare_cr=false, max_line_bytes~),
    decode: (j, ctx) => @cjson.FromJson::from_json(j, ctx),
  }
}

///|
/// Create an `NdjsonStream[T]` using a custom JSON decoder function for each line.
pub fn[T] NdjsonStream::with_decoder(
  body : &ByteStream,
  decode : (@cjson.Json, @cjson.DecodeContext) -> T raise @cjson.JsonDecodeError,
  max_line_bytes~ : Int32 = DEFAULT_MAX_LINE_BYTES,
) -> NdjsonStream[T] {
  {
    reader: LineReader::new(body, allow_bare_cr=false, max_line_bytes~),
    decode,
  }
}

///|
/// Close the underlying byte stream and stop yielding buffered items. Idempotent.
pub fn[T] NdjsonStream::close(self : NdjsonStream[T]) -> Unit {
  self.reader.close()
}

///|
/// Trim only RFC 8259 JSON ASCII whitespace (`0x20`, `0x09`, `0x0A`, `0x0D`).
fn trim_ascii_json_ws(s : String) -> String {
  let len = s.length()
  let mut start : Int32 = 0
  while start < len {
    let c = s.code_unit_at(start).to_int()
    if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
      start += 1
    } else {
      break
    }
  }
  let mut end = len
  while end > start {
    let c = s.code_unit_at(end - 1).to_int()
    if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
      end -= 1
    } else {
      break
    }
  }
  if start == 0 && end == len {
    s
  } else {
    s[start:end].to_owned()
  }
}

///|
/// Read and decode the next non-empty JSON line, or `None` at end-of-stream.
pub async fn[T] NdjsonStream::next(
  self : NdjsonStream[T],
) -> T? raise StreamDecodeError {
  while true {
    let line_bytes_opt = self.reader.read_line_bytes() catch {
      e => raise StreamDecodeError::Transport(e)
    }
    match line_bytes_opt {
      None => return None
      Some(line_bytes) => {
        let line = @runtime.utf8_decode_strict(line_bytes) catch {
          _ =>
            raise StreamDecodeError::Decode(
              line=@runtime.utf8_decode(line_bytes),
              message="invalid UTF-8 in NDJSON line",
            )
        }
        let trimmed = trim_ascii_json_ws(line)
        if trimmed.is_empty() {
          continue
        }
        let json = @rjson.parse_json(trimmed) catch {
          e =>
            raise StreamDecodeError::Decode(line=trimmed, message=e.to_string())
        }
        let ctx = @rjson.JsonReader::root(json).context()
        let val = (self.decode)(json, ctx) catch {
          e =>
            raise StreamDecodeError::Decode(line=trimmed, message=e.to_string())
        }
        return Some(val)
      }
    }
  }
  None
}
