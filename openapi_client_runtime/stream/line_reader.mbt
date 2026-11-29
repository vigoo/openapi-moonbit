// Shared O(N) cursor-based byte line reader with UTF-8 BOM stripping and
// configurable line-length cap for `SseStream` and `NdjsonStream`.

///|
/// Default maximum single line size in bytes (1 MiB) to prevent unbounded
/// buffering DoS on streams without newlines.
pub const DEFAULT_MAX_LINE_BYTES : Int32 = 1048576

///|
priv struct LineReader {
  body : &ByteStream
  buf : Array[Byte]
  mut head : Int32
  mut scan : Int32
  mut bom_checked : Bool
  mut eof : Bool
  mut closed : Bool
  mut skip_next_lf : Bool
  allow_bare_cr : Bool
  max_line_bytes : Int32
}

///|
fn LineReader::new(
  body : &ByteStream,
  allow_bare_cr~ : Bool,
  max_line_bytes~ : Int32,
) -> LineReader {
  {
    body,
    buf: [],
    head: 0,
    scan: 0,
    bom_checked: false,
    eof: false,
    closed: false,
    skip_next_lf: false,
    allow_bare_cr,
    max_line_bytes,
  }
}

///|
fn LineReader::close(self : LineReader) -> Unit {
  self.closed = true
  self.eof = true
  self.buf.clear()
  self.head = 0
  self.scan = 0
  self.body.close()
}

///|
fn LineReader::avail(self : LineReader) -> Int32 {
  self.buf.length() - self.head
}

///|
fn LineReader::compact_if_needed(self : LineReader) -> Unit {
  if self.head == 0 {
    return
  }
  let len = self.buf.length()
  if self.head >= len {
    self.buf.clear()
    self.head = 0
    self.scan = 0
  } else if self.head >= 4096 && self.head * 2 >= len {
    let remaining = len - self.head
    for i in 0..<remaining {
      self.buf[i] = self.buf[self.head + i]
    }
    let _ = self.buf.drain(remaining, len)
    self.scan = self.scan - self.head
    self.head = 0
  }
}

///|
fn LineReader::pop_line_bytes(
  self : LineReader,
) -> Bytes? raise @runtime.TransportError {
  if self.closed {
    return None
  }
  if !self.bom_checked {
    let avail = self.avail()
    if avail == 0 {
      if self.eof {
        self.bom_checked = true
      }
      return None
    }
    if self.buf[self.head] != b'\xef' {
      self.bom_checked = true
    } else if avail == 1 {
      if self.eof {
        self.bom_checked = true
      } else {
        return None
      }
    } else if self.buf[self.head + 1] != b'\xbb' {
      self.bom_checked = true
    } else if avail == 2 {
      if self.eof {
        self.bom_checked = true
      } else {
        return None
      }
    } else {
      self.bom_checked = true
      if self.buf[self.head + 2] == b'\xbf' {
        self.head += 3
        if self.scan < self.head {
          self.scan = self.head
        }
        self.compact_if_needed()
      }
    }
  }
  if self.skip_next_lf && self.avail() > 0 {
    self.skip_next_lf = false
    if self.buf[self.head] == b'\n' {
      self.head += 1
      if self.scan < self.head {
        self.scan = self.head
      }
      self.compact_if_needed()
    }
  }
  let len = self.buf.length()
  if self.scan < self.head {
    self.scan = self.head
  }
  while self.scan < len {
    let b = self.buf[self.scan]
    if b == b'\n' || (self.allow_bare_cr && b == b'\r') {
      let mut line_end = self.scan
      if !self.allow_bare_cr &&
        line_end > self.head &&
        self.buf[line_end - 1] == b'\r' {
        line_end -= 1
      }
      let line_len = line_end - self.head
      if self.max_line_bytes > 0 && line_len > self.max_line_bytes {
        self.close()
        raise @runtime.TransportError::Protocol(
          "stream line length (\{line_len} bytes) exceeded max_line_bytes (\{self.max_line_bytes})",
        )
      }
      let out = Bytes::from_array(self.buf[self.head:line_end])
      if self.allow_bare_cr && b == b'\r' {
        if self.scan + 1 < len {
          if self.buf[self.scan + 1] == b'\n' {
            self.head = self.scan + 2
          } else {
            self.head = self.scan + 1
          }
        } else {
          self.head = self.scan + 1
          self.skip_next_lf = true
        }
      } else {
        self.head = self.scan + 1
      }
      self.scan = self.head
      self.compact_if_needed()
      return Some(out)
    }
    self.scan += 1
  }
  let buffered = self.avail()
  let pending_trailing_cr = !self.allow_bare_cr &&
    !self.eof &&
    buffered == self.max_line_bytes + 1 &&
    self.buf[self.buf.length() - 1] == b'\r'
  if self.max_line_bytes > 0 &&
    buffered > self.max_line_bytes &&
    !pending_trailing_cr {
    self.close()
    raise @runtime.TransportError::Protocol(
      "stream line buffer (\{buffered} bytes) exceeded max_line_bytes (\{self.max_line_bytes})",
    )
  }
  if self.eof && buffered > 0 {
    let mut line_end = self.buf.length()
    if !self.allow_bare_cr &&
      line_end > self.head &&
      self.buf[line_end - 1] == b'\r' {
      line_end -= 1
    }
    let line_len = line_end - self.head
    if self.max_line_bytes > 0 && line_len > self.max_line_bytes {
      self.close()
      raise @runtime.TransportError::Protocol(
        "stream line length (\{line_len} bytes) exceeded max_line_bytes (\{self.max_line_bytes})",
      )
    }
    let out = Bytes::from_array(self.buf[self.head:line_end])
    self.buf.clear()
    self.head = 0
    self.scan = 0
    return Some(out)
  }
  None
}

///|
async fn LineReader::read_line_bytes(
  self : LineReader,
) -> Bytes? raise @runtime.TransportError {
  while true {
    if self.closed {
      return None
    }
    match self.pop_line_bytes() {
      Some(line) => return Some(line)
      None => {
        if self.eof {
          return None
        }
        match self.body.read() {
          Some(chunk) =>
            for i in 0..<chunk.length() {
              self.buf.push(chunk[i])
            }
          None => self.eof = true
        }
      }
    }
  }
  None
}
